class_name PushManager extends Node

const SIMULATION_SCALE: float = 1000.0

# 🟢 Knockback 減速模式 Enum
enum DecelMode {
	POWER,           # 幂函數減速
	EASE_OUT,        # 緩動出（開始快減速，後期平緩）
	EASE_IN_OUT,     # 緩動進出（S形曲線）
	LINEAR_THRESHOLD # 線性閾值（分段式）
}

# 🟢 【調試開關】可在 Inspector 中快速切換詳細輸出
@export_group("Debug Settings")
@export var debug_knockback_velocity_calc: bool = true  # 反推速度計算的詳細輸出
@export var debug_knockback_execution: bool = true      # Knockback 執行的每幀詳細輸出
@export var debug_position_tracking: bool = true        # 位置追蹤的詳細輸出

@export var PUSH_FRICTION: float = 66.0
@export var collision_epsilon: float = 5.0
@export var arena_left: float = 0.0
@export var arena_right: float = 1600.0
@export var ground_push_multiplier: float = 0.6  # 地面推開倍數
@export var jump_push_multiplier: float = 0.6   # 跳躍推開倍數 (默認 0.6 = 地面推開倍數，0 會禁用空中推送)

# 🟢 Knockback 減速曲線控制組（在 Inspector 中可自由調整）
@export_group("Knockback Deceleration Curve")
@export var knockback_deceleration_mode: DecelMode = DecelMode.POWER  # 下拉選單選擇減速模式
@export var knockback_deceleration_power: float = 2.0  # 用於 POWER 模式：1.0=線性, 2.0=二次方, 3.0+=越來越快減速
@export var knockback_ease_strength: float = 1.5  # 用於 EASE_OUT 模式：控制緩動強度 (1.0-3.0)
@export var knockback_linear_threshold: float = 0.3  # 用於 LINEAR_THRESHOLD 模式：何時開始減速 (0.0-1.0)
@export var knockback_minimum_velocity_ratio: float = 0.05  # 最小速度比例 (0.0-0.5)，防止完全停止

var players: Array = []
var _frame_start_x: Dictionary = {}


class PushResolveLate extends Node:
	var manager: PushManager

	func _physics_process(_delta: float) -> void:
		if manager:
			manager.resolve_pushboxes_after_move()

# Collider math lives in PushSim so overlap tests stay scene-tree free.
const Collider = PushSim.Collider

func get_depth(a: PushSim.Collider, b: PushSim.Collider) -> Vector2i:
	return PushSim.get_depth(a, b)

# 🟢 計算 Knockback 減速倍數 - 支援多種曲線模式
func calculate_knockback_speed_multiplier(remaining_ratio: float) -> float:
	"""
	remaining_ratio: 0.0 (完成) ~ 1.0 (開始)
	返回值：速度倍數 0.0 ~ 1.0
	"""
	match knockback_deceleration_mode:
		# 模式 1: 幂函數（Power）- 最簡單直接
		DecelMode.POWER:
			return pow(remaining_ratio, knockback_deceleration_power)
		
		# 模式 2: 緩動出（Ease Out）- 開始快減速，後期平緩
		DecelMode.EASE_OUT:
			# 1 - (1 - remaining_ratio)^strength
			var inverse = 1.0 - remaining_ratio
			return 1.0 - pow(inverse, knockback_ease_strength)
		
		# 模式 3: 緩動進出（Ease In Out）- 開始減速緩，中間快，後期緩
		DecelMode.EASE_IN_OUT:
			if remaining_ratio < 0.5:
				var t = remaining_ratio * 2.0
				return 0.5 * pow(t, knockback_ease_strength)
			else:
				var t = (remaining_ratio - 0.5) * 2.0
				return 0.5 + 0.5 * (1.0 - pow(1.0 - t, knockback_ease_strength))
		
		# 模式 4: 線性閾值（Linear Threshold）- 開始線性，超過閾值後快速減速
		DecelMode.LINEAR_THRESHOLD:
			if remaining_ratio >= knockback_linear_threshold:
				# 線性區間
				return remaining_ratio
			else:
				# 快速減速區間
				var normalized = remaining_ratio / knockback_linear_threshold
				return knockback_linear_threshold * pow(normalized, knockback_deceleration_power)
		
		_:  # 默認使用 Power 模式
			return pow(remaining_ratio, knockback_deceleration_power)

# 🟢 反推初始速度：根據目標距離和衰減曲線，計算所需的初始速度
func calculate_required_knockback_velocity(target_distance_units: int, total_frames: int, debug_player_name: String = "") -> float:
	"""
	根據目標距離和 hitstun 幀數，反推初始速度
	
	原理：
	- 每幀的位移 = 初始速度 × 衰減倍數
	- 總距離 = 求和（每幀位移）= 初始速度 × 求和（衰減倍數）
	- 初始速度 = 目標距離 / 求和（衰減倍數）
	
	參數：
	- target_distance_units: 目標距離（固定點單位，已乘以 SIMULATION_SCALE）
	- total_frames: hitstun 或 blockstun 的總幀數
	- debug_player_name: 調試用的角色名稱（可選）
	
	返回：
	- 所需的初始速度（固定點單位）
	"""
	if total_frames <= 0:
		return 0.0
	
	# 計算衰減係數的總和（積分近似）
	var deceleration_sum: float = 0.0
	var frame_multipliers: Array = []  # 調試用：記錄每幀的衰減倍數
	
	for frame in range(total_frames):
		var remaining_ratio = float(total_frames - frame) / float(total_frames)
		var speed_multiplier = calculate_knockback_speed_multiplier(remaining_ratio)
		deceleration_sum += speed_multiplier
		frame_multipliers.append(speed_multiplier)
	
	# 反推初始速度
	if deceleration_sum <= 0:
		return 0.0
	
	# 🟢 【關鍵修復】考慮 delta 時間步長（Movement.gd 中 fixed_position += velocity * delta）
	# 總移動 = Σ(velocity * speed_multiplier * delta) = velocity * delta * deceleration_sum
	# 因此：velocity = total_distance / (delta * deceleration_sum)
	var physics_fps = Engine.physics_ticks_per_second  # 120 FPS
	var delta_factor = float(physics_fps)  # 補償 delta = 1/120
	var required_velocity = float(target_distance_units) * delta_factor / deceleration_sum
	
	return required_velocity

# 🟢 輔助函數：取得衰減模式的名稱
func _get_decel_mode_name() -> String:
	match knockback_deceleration_mode:
		DecelMode.POWER:
			return "POWER (power: %.1f)" % knockback_deceleration_power
		DecelMode.EASE_OUT:
			return "EASE_OUT (strength: %.1f)" % knockback_ease_strength
		DecelMode.EASE_IN_OUT:
			return "EASE_IN_OUT (strength: %.1f)" % knockback_ease_strength
		DecelMode.LINEAR_THRESHOLD:
			return "LINEAR_THRESHOLD (threshold: %.1f)" % knockback_linear_threshold
		_:
			return "UNKNOWN"

func _ready() -> void:
	players = get_tree().get_nodes_in_group("players")
	add_to_group("push_manager")
	# Players are spawned later and keep default priority 0. This pass runs
	# after their movement so a same-frame air tunnel can be undone.
	var late := PushResolveLate.new()
	late.name = "PushResolveLate"
	late.manager = self
	# Higher physics priority runs later in this Godot 4 build, so 100
	# lands after the fighters' default-priority movement.
	late.process_physics_priority = 100
	add_child(late)

## AI-compat B1 slice 5: live push writes are retired under pure
## drive. PureSimCore models knockback/block/corner-push
## velocity, lock timers and pushbox separation (throw /
## penetrable / skip skips, tunnel restore, max distance, arena
## clamp); PUSH_* fields are write-back authoritative, so the
## live writes only fought write-back within the frame. Still
## runs with PURE_DRIVE=0 (complete old shell); deleting the
## code waits until the hatch is retired (stage B end).
## calculate_required_knockback_velocity / is_at_corner stay:
## pure helpers live handlers still call.
func _pure_drive_active() -> bool:
	var world: Node = get_tree().get_first_node_in_group("world") if get_tree() else null
	return world != null and world.has_method("pure_drive_active") \
		and world.pure_drive_active()


func _physics_process(delta: float) -> void:
	if _pure_drive_active():
		return
	players = get_tree().get_nodes_in_group("players")
	if players.size() < 2:
		return
	_frame_start_x.clear()
	for player in players:
		_frame_start_x[player] = int(player.fixed_position.x)

	# 處理計時器
	var in_hitstop: bool = _is_hitstop_active()
	for player in players:
		# ── 【空中重置】水平速度由 AirReset 獨佔 ──
		# 空中重置狀態下的 X 軸推力是「一組固定向量 + 空氣阻力」，
		# 不能再被 knockback / block knockback / corner push 每幀改寫，
		# 否則重置向量會在下一個物理幀就被覆蓋（舊版就是這樣壞掉的）。
		if FighterState.is_air_reset_active(player):
			player.knockback_frames = 0
			player.hit_push_velocity = 0.0
			player.block_knockback_frames = 0
			player.corner_push_frames = 0
			continue

		# Stage 2：此處原有一段 `if player.is_push_back:` 的推開減速分支，已刪除。
		# `is_push_back` 全倉庫唯一的寫入點就在該分支自己的 else 裡（寫 false），
		# 沒有任何程式碼把它設為 true，整段因此永不執行；
		# 它引用的 push_back_velocity/frames 也同樣從未被賦值。

		# ────────────────────────────────────────────────────────────────────────
		# ── 【Knockback 執行 - 獨立於 hitstun，確保完整執行】──
		# ────────────────────────────────────────────────────────────────────────
		if player.knockback_frames > 0:
			# 🔴 DEBUG: 首次執行 knockback 時記錄時間（供統計用）
			# Stage 2：同處原本還會寫 `knockback_start_x`（起始位置），
			# 但沒有任何地方讀它，一併刪除。
			if player.knockback_start_time <= 0:
				player.knockback_start_time = Time.get_ticks_msec() / 1000.0

		# 計算衰減倍數（二次方衰減曲線）
			# 使用 initial_knockback_frames（初始值，固定不變），而非 hitstun_frames（會變動）
			var total_knockback_frames = player.initial_knockback_frames
			if total_knockback_frames <= 0:
				total_knockback_frames = 1  # 避免除以 0
			
			var remaining_ratio: float = player.knockback_frames / float(total_knockback_frames)
			# 🟢 使用新的多模式減速曲線計算函數
			var speed_multiplier: float = calculate_knockback_speed_multiplier(remaining_ratio)
			player.fixed_velocity.x = int(-player.hit_push_velocity * speed_multiplier * player.facing_direction)
			
			# 🔴 重要：knockback_frames 的遞減現在在 Fighter._physics_process 中處理
			# 這裡只負責計算並應用速度，不負責遞減幀數
			var _old_frames = player.knockback_frames
			
			# Knockback結束檢查
			if player.knockback_frames <= 0:
				player.knockback_frames = 0
				player.hit_push_velocity = 0.0
				player.hit_push_initial_velocity = 0.0
				player.knockback_start_time = 0.0
				player.fixed_velocity.x = 0
		
		# ────────────────────────────────────────────────────────────────────────
		# ── 【Block Knockback 執行（幀計數系統）】──
		# ────────────────────────────────────────────────────────────────────────
		if player.block_knockback_frames > 0:
			# 計算衰減倍數（使用與 Hit Knockback 相同的曲線系統）
			var total_block_knockback_frames = player.initial_block_knockback_frames
			if total_block_knockback_frames <= 0:
				total_block_knockback_frames = 1  # 避免除以 0
			
			var remaining_ratio: float = player.block_knockback_frames / float(total_block_knockback_frames)
			var speed_multiplier: float = calculate_knockback_speed_multiplier(remaining_ratio)
			player.fixed_velocity.x = int(-player.block_push_initial_velocity * speed_multiplier * player.facing_direction)
			
			# Block Knockback 結束檢查
			if player.block_knockback_frames <= 0:
				player.block_knockback_frames = 0
				player.block_push_initial_velocity = 0.0
				player.fixed_velocity.x = 0
		
		# ────────────────────────────────────────────────────────────────────────
		# ── 【Corner Push 執行（使用與 Knockback 相同的機制）】──
		# ────────────────────────────────────────────────────────────────────────
		if player.corner_push_frames > 0:
			# 首次執行時記錄起始位置
			if player.corner_push_start_x <= 0 or player.corner_push_start_x == player.position.x:
				player.corner_push_start_x = player.position.x
			
			# 計算衰減倍數（使用與 Knockback 相同的曲線系統）
			var total_corner_push_frames = player.initial_corner_push_frames
			if total_corner_push_frames <= 0:
				total_corner_push_frames = 1  # 避免除以 0
			
			var remaining_ratio: float = player.corner_push_frames / float(total_corner_push_frames)
			var speed_multiplier: float = calculate_knockback_speed_multiplier(remaining_ratio)
			player.fixed_velocity.x = int(-player.corner_push_velocity * speed_multiplier * player.facing_direction)
			
			# Corner Push 結束檢查
			if player.corner_push_frames <= 0:
				var moved_distance = abs(player.position.x - player.corner_push_start_x)
				if debug_knockback_execution:
					Debug.log("[CORNER PUSH SUMMARY] %s - moved: %.2f px" % [player.name, moved_distance])
				player.corner_push_frames = 0
				player.corner_push_velocity = 0.0
				player.fixed_velocity.x = 0
		
		# ────────────────────────────────────────────────────────────────────────
		# ── 【Stage 1】hit/block/knockfly lock 計時器：int 物理幀 ──
		# fighter.gd 在 hitstop 期間早退，但 PushManager 仍會跑。
		# 舊的 `-= delta` 會被 Engine.time_scale=0.02 拉長最多 50×；
		# 改幀後每物理幀 -1，並在 hitstop 期間凍結，與 hitstun_frames 對齊。
		# ────────────────────────────────────────────────────────────────────────
		if FighterState.is_hit_active(player):
			if player.hit_lock_frames > 0 and not in_hitstop:
				player.hit_lock_frames -= 1
				if player.hit_lock_frames <= 0:
					player.hit_lock_frames = 0
		if player.block_lock_frames > 0:
			if not in_hitstop:
				player.block_lock_frames -= 1
				# @deprecated 舊 block push 計時器，與 block_lock 同步遞減
				if player.block_push_frames > 0:
					player.block_push_frames -= 1
			if player.block_lock_frames <= 0:
				player.is_crouch_blocking = false
				player.block_type = "none"
				player.block_push_frames = 0
				# 注意：block_knockback_frames 的遞減現在在 Fighter._physics_process 中處理
		if player.knockfly_frames > 0:
			if not in_hitstop:
				player.knockfly_frames -= 1
			var duration_frames: int = player.knockfly_duration_frames
			if duration_frames <= 0:
				duration_frames = 1
			var remaining_ratio: float = float(player.knockfly_frames) / float(duration_frames)
			# Stage 2：原本這裡依 `is_air_hit_knockfly` 在線性/二次衰減之間二選一，
			# 但該旗標全倉庫沒有任何寫入點（恆為 false），線性分支不可達。
			# 直接保留實際生效的二次衰減曲線，行為一幀不變。
			player.fixed_velocity.x = int(player.knockfly_velocity_x * pow(remaining_ratio, 2))
			var delta_x = abs(player.global_position.x - player.prev_position.x)
			player.knockfly_accumulated_distance += delta_x
			if player.knockfly_accumulated_distance >= player.knockfly_max_distance:
				player.fixed_velocity.x = 0
				player.knockfly_velocity_x = 0.0
			if player.knockfly_frames <= 0 and FighterState.is_knockfly_active(player):
				if player.has_method("is_health_depleted") and player.is_health_depleted():
					pass
				else:
					player.fixed_velocity.x = 0
					player.knockfly_velocity_x = 0.0
					player.knockfly_accumulated_distance = 0.0
					if player.animation_player:
						player.animation_player.speed_scale = 1.0

	# 推開處理
	# 🟢 Hitstop：定格期間**不得**改變任何角色的位置。
	# pushbox 分離會直接寫 fixed_position / global_position，若在定格中照跑，
	# 攻擊者仍開著的 Hitbox 會被推得離開再重新進入對手的 Hurtbox，
	# 於是同一次揮拳被判定成第二次命中（hitstop_frames 越大越容易發生）。
	# 定格結束後下一幀就會照常分離，最終位置不變。
	for i in range(players.size()):
		if in_hitstop:
			break
		var parent = players[i]
		var move_set = parent.get_node_or_null("MoveSet")
		var is_penetrable = false
		if move_set:
			# Check if the active move is penetrable
			is_penetrable = move_set.is_spmove and move_set.current_move_state.active_move and move_set.current_move_state.active_move.penetrable
		
		# 🟢 【THROW SYSTEM FIX】Skip pushbox during throw
		var parent_in_throw = false
		if "is_being_thrown" in parent and FighterState.is_being_thrown_active(parent) and not FighterState.is_knockfly_active(parent):
			parent_in_throw = true  # Victim: being thrown (skip only when not knocked fly)
		# Stage 2 切片 2：摔投 id 的字面值對收攏到 FighterState.is_throw_attack_id。
		if "attack_type" in parent and FighterState.is_throw_attack_id(parent.attack_type) and not FighterState.is_knockfly_active(parent):
			parent_in_throw = true  # Attacker: executing throw (skip only when not knocked fly)
		
		if is_penetrable or parent.skip_pushbox or parent_in_throw:
			continue
		
		for j in range(i + 1, players.size()):
			var other = players[j]
			var other_move_set = other.get_node_or_null("MoveSet")
			var other_is_penetrable = false
			if other_move_set:
				# Check if the active move is penetrable
				other_is_penetrable = other_move_set.is_spmove and other_move_set.current_move_state.active_move and other_move_set.current_move_state.active_move.penetrable
			
			# 🟢 【THROW SYSTEM FIX】Skip pushbox during throw
			var other_in_throw = false
			if "is_being_thrown" in other and FighterState.is_being_thrown_active(other) and not FighterState.is_knockfly_active(other):
				other_in_throw = true  # Victim: being thrown (skip only when not knocked fly)
			if "attack_type" in other and FighterState.is_throw_attack_id(other.attack_type) and not FighterState.is_knockfly_active(other):
				other_in_throw = true  # Attacker: executing throw (skip only when not knocked fly)
			
			if other_is_penetrable or other.skip_pushbox or other_in_throw:
				continue


			var pushbox_offset_a = parent.get_node("Pushbox").position if parent.has_node("Pushbox") else Vector2.ZERO
			var pushbox_offset_b = other.get_node("Pushbox").position if other.has_node("Pushbox") else Vector2.ZERO
			var parent_in_spmove_jump = move_set != null and \
				move_set.is_spmove and \
				move_set.current_move_state != null and \
				move_set.current_move_state.has_jumped
			var other_in_spmove_jump = other_move_set != null and \
				other_move_set.is_spmove and \
				other_move_set.current_move_state != null and \
				other_move_set.current_move_state.has_jumped
			var world = get_tree().get_first_node_in_group("world")
			var has_world: bool = world != null
			var floor_y: int = world.FLOOR_Y if has_world else 200000
			PushSim.resolve_pair(
				parent,
				other,
				pushbox_offset_a,
				pushbox_offset_b,
				parent_in_spmove_jump,
				other_in_spmove_jump,
				floor_y,
				has_world,
				collision_epsilon,
				arena_left,
				arena_right,
				ground_push_multiplier,
				jump_push_multiplier,
				SIMULATION_SCALE
			)
		if players.size() == 2:
			var left_player = players[0] if players[0].fixed_position.x < players[1].fixed_position.x else players[1]
			var right_player = players[1] if players[0].fixed_position.x < players[1].fixed_position.x else players[0]
			PushSim.enforce_max_distance(left_player, right_player, collision_epsilon, SIMULATION_SCALE)

	# 邊界限制
	for player in players:
		PushSim.clamp_to_arena(player, arena_left, arena_right, SIMULATION_SCALE)

func resolve_pushboxes_after_move() -> void:
	if _pure_drive_active():
		return
	players = get_tree().get_nodes_in_group("players")
	if players.size() < 2:
		return
	if _is_hitstop_active():
		return

	for i in range(players.size()):
		var parent = players[i]
		var move_set = parent.get_node_or_null("MoveSet")
		var is_penetrable = false
		if move_set:
			is_penetrable = move_set.is_spmove and move_set.current_move_state.active_move and move_set.current_move_state.active_move.penetrable
		var parent_in_throw = false
		if "is_being_thrown" in parent and FighterState.is_being_thrown_active(parent) and not FighterState.is_knockfly_active(parent):
			parent_in_throw = true
		if "attack_type" in parent and FighterState.is_throw_attack_id(parent.attack_type) and not FighterState.is_knockfly_active(parent):
			parent_in_throw = true
		if is_penetrable or parent.skip_pushbox or parent_in_throw:
			continue

		for j in range(i + 1, players.size()):
			var other = players[j]
			var other_move_set = other.get_node_or_null("MoveSet")
			var other_is_penetrable = false
			if other_move_set:
				other_is_penetrable = other_move_set.is_spmove and other_move_set.current_move_state.active_move and other_move_set.current_move_state.active_move.penetrable
			var other_in_throw = false
			if "is_being_thrown" in other and FighterState.is_being_thrown_active(other) and not FighterState.is_knockfly_active(other):
				other_in_throw = true
			if "attack_type" in other and FighterState.is_throw_attack_id(other.attack_type) and not FighterState.is_knockfly_active(other):
				other_in_throw = true
			if other_is_penetrable or other.skip_pushbox or other_in_throw:
				continue
			if not _frame_start_x.has(parent) or not _frame_start_x.has(other):
				continue

			var pushbox_offset_a = parent.get_node("Pushbox").position if parent.has_node("Pushbox") else Vector2.ZERO
			var pushbox_offset_b = other.get_node("Pushbox").position if other.has_node("Pushbox") else Vector2.ZERO
			var parent_in_spmove_jump = move_set != null and \
				move_set.is_spmove and \
				move_set.current_move_state != null and \
				move_set.current_move_state.has_jumped
			var other_in_spmove_jump = other_move_set != null and \
				other_move_set.is_spmove and \
				other_move_set.current_move_state != null and \
				other_move_set.current_move_state.has_jumped
			var world = get_tree().get_first_node_in_group("world")
			var has_world: bool = world != null
			var floor_y: int = world.FLOOR_Y if has_world else 200000
			PushSim.restore_if_tunneled(
				parent,
				other,
				int(_frame_start_x[parent]),
				int(_frame_start_x[other]),
				pushbox_offset_a,
				pushbox_offset_b,
				parent_in_spmove_jump,
				other_in_spmove_jump,
				floor_y,
				has_world,
				collision_epsilon,
				arena_left,
				arena_right,
				ground_push_multiplier,
				jump_push_multiplier,
				SIMULATION_SCALE
			)

	for player in players:
		var arena_left_fixed = round(arena_left * SIMULATION_SCALE)
		var arena_right_fixed = round(arena_right * SIMULATION_SCALE)
		var half_fixed = round(player.colbox_half_width * SIMULATION_SCALE)
		player.fixed_position.x = clampi(player.fixed_position.x, arena_left_fixed + half_fixed, arena_right_fixed - half_fixed)
		player.global_position.x = player.fixed_position.x / SIMULATION_SCALE


func _is_hitstop_active() -> bool:
	var world_node = get_tree().get_first_node_in_group("world")
	if world_node == null:
		return false
	var slowmo = world_node.get_node_or_null("SlowMoController")
	return slowmo != null and bool(slowmo.get("is_hit_slowmo"))

func is_at_corner(player: Node) -> bool:
	return PushSim.is_at_corner(
		player.fixed_position.x,
		player.colbox_half_width,
		collision_epsilon,
		arena_left,
		arena_right,
		SIMULATION_SCALE
	)
