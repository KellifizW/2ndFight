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
	add_to_group("push_manager")


## Push resolution is pure-core only (B1 slice 5 retired the live
## writes; B2 deleted _physics_process/resolve_pushboxes_after_move).
## This node remains for the pure helpers live handlers still call:
## calculate_required_knockback_velocity / is_at_corner / get_depth.


func is_at_corner(player: Node) -> bool:
	return PushSim.is_at_corner(
		player.fixed_position.x,
		player.colbox_half_width,
		collision_epsilon,
		arena_left,
		arena_right,
		SIMULATION_SCALE
	)
