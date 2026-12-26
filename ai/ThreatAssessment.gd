class_name ThreatAssessment extends Node

enum ThreatLevel { NONE, LOW, MEDIUM, HIGH, CRITICAL }

class ThreatInfo:
	var level: ThreatLevel = ThreatLevel.NONE
	var source: String = ""
	var frames_until_hit: int = 999
	var recommended_response: String = ""

# ============================================================
# PROJECTILE TRACKING CACHE
# ============================================================
var tracked_projectiles: Array = []
var projectile_check_timer: float = 0.0
const PROJECTILE_CHECK_INTERVAL: float = 0.15  # Check every 9 frames at 60 FPS

@export var enable_projectile_cache: bool = true

# ============================================================
# HITBOX CACHE INTEGRATION
# ============================================================
# 使用真實 Hitbox 數據替代硬編碼距離
var hitbox_cache: HitboxCache = null

# 保留作為後備（當 HitboxCache 不可用時）
var attack_ranges_fallback: Dictionary = {
	"st_lp": 60.0, "st_mp": 75.0, "st_hp": 95.0, "st_lk": 80.0, "st_mk": 95.0, "st_hk": 110.0,
	"cr_lp": 55.0, "cr_mp": 70.0, "cr_hp": 85.0, "cr_lk": 75.0, "cr_mk": 90.0, "cr_hk": 105.0,
	"fireball": 600.0, "dp": 85.0, "powerkk": 120.0, "spnk": 95.0, "hdk": 90.0
}

var startup_frames: Dictionary = {
	"st_lp": 4, "st_mp": 5, "st_hp": 8, "st_lk": 5, "st_mk": 7, "st_hk": 9,
	"cr_lp": 3, "cr_mp": 4, "cr_hp": 6, "cr_lk": 4, "cr_mk": 6, "cr_hk": 8,
	"fireball": 15, "dp": 3, "powerkk": 12, "spnk": 10, "hdk": 12
}

const LOGIC_FPS: float = 60.0
const FIREBALL_CLOSE_BLOCK_FRAMES: int = 15
const FIREBALL_REACTION_FRAMES: int = 30
const FIREBALL_JUMP_WINDOW_FRAMES: int = 42
const FIREBALL_LOW_THREAT_FRAMES: int = 60

# 調試模式
@export var debug_mode: bool = false

func _ready() -> void:
	# 延遲獲取 HitboxCache，確保它已初始化
	call_deferred("_init_hitbox_cache")

func _process(delta: float) -> void:
	"""Update projectile check timer"""
	if enable_projectile_cache and projectile_check_timer > 0:
		projectile_check_timer -= delta

func _init_hitbox_cache() -> void:
	"""初始化 HitboxCache 引用"""
	hitbox_cache = get_tree().get_first_node_in_group("hitbox_cache")
	
	if not hitbox_cache:
		if debug_mode:
			push_warning("[THREAT EVAL] 警告：HitboxCache 未找到，將使用後備距離數據")
	else:
		if debug_mode:
			Debug.log("[THREAT EVAL] HitboxCache 已連接")

func evaluate_threats(ai_player: Player, opponent: Player) -> ThreatInfo:
	var threat = ThreatInfo.new()
	
	# 檢查地面攻擊（包含必殺技：is_attacking 是普通攻擊旗標，is_spmove 是必殺技旗標）
	var opponent_move_set = opponent.get_node_or_null("MoveSet")
	var opponent_doing_special = opponent_move_set != null and "is_spmove" in opponent_move_set and opponent_move_set.is_spmove
	if FighterState.is_attacking_active(opponent) or opponent_doing_special:
		var attack_threat = _evaluate_attack_threat(ai_player, opponent)
		if attack_threat.level > threat.level:
			threat = attack_threat
	
	# 檢查火球
	var projectile_threat = _evaluate_projectile_threat(ai_player, opponent)
	if projectile_threat.level > threat.level:
		threat = projectile_threat
	
	# 檢查空中攻擊
	if not opponent.is_on_floor() and opponent.get("is_air_attacking"):
		var air_threat = _evaluate_air_attack_threat(ai_player, opponent)
		if air_threat.level > threat.level:
			threat = air_threat
	
	return threat

func _evaluate_attack_threat(ai_player: Player, opponent: Player) -> ThreatInfo:
	var threat = ThreatInfo.new()
	var attack_type = opponent.attack_type if "attack_type" in opponent else "st_mp"
	threat.source = attack_type
	
	var distance = abs(ai_player.global_position.x - opponent.global_position.x)
	
	# ============================================================
	# 使用真實 Hitbox 數據
	# ============================================================
	var attack_range: float = 100.0
	var has_hitbox_collision: bool = false
	
	if hitbox_cache and hitbox_cache.is_initialized:
		# 使用 HitboxCache 獲取真實攻擊範圍
		attack_range = hitbox_cache.get_attack_range(opponent.character_id, attack_type)
		# HitboxCache 沒有必殺技資料時會回傳預設 25px，改用 fallback 表
		if attack_range < 30.0 and attack_ranges_fallback.has(attack_type):
			attack_range = attack_ranges_fallback[attack_type]
		
		# 進行真實的 AABB 碰撞檢測
		var opponent_facing = opponent.get("facing_direction") if "facing_direction" in opponent else 1.0
		has_hitbox_collision = hitbox_cache.check_hitbox_collision(
			opponent.global_position,
			opponent.character_id,
			attack_type,
			ai_player.global_position,
			ai_player.character_id,
			opponent_facing
		)
		
		if debug_mode:
			var ai_hurtbox = hitbox_cache.get_hurtbox_data(ai_player.character_id)
			Debug.log("\n[THREAT EVAL] %s 檢查威脅 from %s..." % [ai_player.name, opponent.name])
			Debug.log("  📍 距離: %.1f px" % distance)
			Debug.log("  📍 攻擊範圍: %.1f px (真實 Hitbox)" % attack_range)
			Debug.log("  📍 AI Hurtbox 尺寸: %s" % ai_hurtbox.size)
			Debug.log("  📍 Hitbox 碰撞檢測: %s" % ("有重疊" if has_hitbox_collision else "無重疊"))
	else:
		# 後備：使用硬編碼距離
		attack_range = attack_ranges_fallback.get(attack_type, 100.0)
	
	# ============================================================
	# 威脅評估（優先使用碰撞檢測結果）
	# ============================================================
	
	# 如果有真實碰撞，立即設為 CRITICAL
	if has_hitbox_collision:
		threat.level = ThreatLevel.CRITICAL
		threat.frames_until_hit = 0
		threat.recommended_response = _get_optimal_defense(attack_type)
		
		if debug_mode:
			Debug.log("  🚨 威脅等級: CRITICAL (Hitbox 碰撞)")
		
		return threat
	
	# 否則使用距離判斷
	if distance > attack_range:
		if debug_mode:
			Debug.log("  ✅ 無威脅 (超出範圍)")
		return threat
	
	threat.frames_until_hit = _calculate_frames_to_hit(ai_player, opponent, attack_type)
	
	if threat.frames_until_hit < 8:
		threat.level = ThreatLevel.CRITICAL
		threat.recommended_response = _get_optimal_defense(attack_type)
		if debug_mode:
			Debug.log("  🚨 威脅等級: CRITICAL (<%d 幀)" % threat.frames_until_hit)
	elif threat.frames_until_hit < 15:
		threat.level = ThreatLevel.HIGH
		threat.recommended_response = "stand_block"
		if debug_mode:
			Debug.log("  ⚠️ 威脅等級: HIGH (<%d 幀)" % threat.frames_until_hit)
	elif threat.frames_until_hit < 25:
		threat.level = ThreatLevel.MEDIUM
		threat.recommended_response = "backdash"
		if debug_mode:
			Debug.log("  📊 威脅等級: MEDIUM (<%d 幀)" % threat.frames_until_hit)
	
	return threat

func _evaluate_projectile_threat(ai_player: Player, opponent: Player) -> ThreatInfo:
	var threat = ThreatInfo.new()
	
	# Refresh projectile list periodically
	if enable_projectile_cache:
		if projectile_check_timer <= 0:
			tracked_projectiles = get_tree().get_nodes_in_group("fireball")
			projectile_check_timer = PROJECTILE_CHECK_INTERVAL
			
			if debug_mode:
				Debug.log("[THREAT EVAL] Refreshed projectile cache: %d fireballs" % tracked_projectiles.size())
		else:
			# Clean up invalid projectiles from cache between refreshes
			var valid_projectiles: Array = []
			for proj in tracked_projectiles:
				if is_instance_valid(proj):
					valid_projectiles.append(proj)
			tracked_projectiles = valid_projectiles
	else:
		# Fallback to original behavior
		tracked_projectiles = get_tree().get_nodes_in_group("fireball")
	
	# Process cached projectiles
	for proj in tracked_projectiles:
		# 檢查火球是否屬於對手
		var proj_owner_id = proj.get("owner_character_id") if "owner_character_id" in proj else ""
		var ai_character_id = ai_player.character_id if "character_id" in ai_player else ""
		
		if proj_owner_id == ai_character_id:
			continue
		
		# 檢查火球是否活躍
		var is_active = proj.get("is_active") if "is_active" in proj else true
		if not is_active:
			continue
		
		var distance = abs(proj.global_position.x - ai_player.global_position.x)
		var velocity = proj.get("velocity") if "velocity" in proj else Vector2(300, 0)
		var speed_value = proj.get("speed") if "speed" in proj else 800.0
		
		# 使用實際速度計算衝擊幀數
		var actual_speed = speed_value if velocity.x == 0 else abs(velocity.x)
		var frames_to_impact = int((distance / actual_speed) * LOGIC_FPS) if actual_speed > 0 else 999
		
		# 檢查火球方向（是否朝向AI玩家）
		var proj_direction = proj.get("direction") if "direction" in proj else 1
		var relative_dir = sign(ai_player.global_position.x - proj.global_position.x)
		
		# 【新增詳細日誌】Fireball 檢測信息
		var frame_count = Engine.get_physics_frames()
		if frame_count % 5 == 0:  # 每5幀打印一次，避免日誌過度
			Debug.log("[FIREBALL THREAT] Frame=%d | Detect=%s | Dir=%.0f(proj) vs %.0f(rel) | Dist=%.1f | Speed=%.1f | ETA=%.2fs(%d frames)" % [
				frame_count,
				"✓" if proj_direction == relative_dir else "✗",
				proj_direction,
				relative_dir,
				distance,
				actual_speed,
				distance / actual_speed if actual_speed > 0 else 0,
				frames_to_impact
			])
			Debug.log("  📍 Fireball Pos: (%.1f, %.1f) | AI Pos: (%.1f, %.1f) | Y差: %.1f" % [
				proj.global_position.x,
				proj.global_position.y,
				ai_player.global_position.x,
				ai_player.global_position.y,
				abs(proj.global_position.y - ai_player.global_position.y)
			])
			Debug.log("  🎯 Velocity: %s | Speed: %.1f (from proj)" % [velocity, speed_value])
		
		# 如果火球不是朝向AI玩家，跳過
		if proj_direction != relative_dir:
			continue
		
		if frames_to_impact < threat.frames_until_hit:
			threat.frames_until_hit = frames_to_impact
			threat.source = "fireball"
			
			# 【優化日誌】只在威胁等级改变时输出
			var old_response = threat.recommended_response
			var y_diff = abs(proj.global_position.y - ai_player.global_position.y)
			
			# 根據距離和時間選擇最佳應對策略
			if frames_to_impact < FIREBALL_CLOSE_BLOCK_FRAMES:  # 非常接近（<0.25秒）
				threat.level = ThreatLevel.CRITICAL
				# 近距離：格擋是最安全的選擇
				threat.recommended_response = "stand_block"
				if frame_count % 5 == 0:  # CRITICAL每5幀輸出一次
					Debug.log("[FIREBALL THREAT EVAL] Frame=%d | CRITICAL(<%dF) | Dist=%.1f Y=%.1f | Response: %s" % [
						frame_count, frames_to_impact, distance, y_diff, threat.recommended_response
					])
			
			elif frames_to_impact < FIREBALL_REACTION_FRAMES:  # 接近（0.25-0.5秒）
				threat.level = ThreatLevel.HIGH
				if distance < 150:
					# 近距離：格擋
					threat.recommended_response = "stand_block"
				elif distance < 280:
					# 中距離：向前跳躍穿過火球
					threat.recommended_response = "jump_forward"
				else:
					# 較遠但已接近：垂直跳比過早前跳安全
					threat.recommended_response = "jump_neutral"
				if frame_count % 10 == 0:  # HIGH每10幀輸出一次
					Debug.log("[FIREBALL THREAT EVAL] Frame=%d | HIGH(%dF) | Dist=%.1f Y=%.1f | Response: %s" % [
						frame_count, frames_to_impact, distance, y_diff, threat.recommended_response
					])
			
			elif frames_to_impact < FIREBALL_JUMP_WINDOW_FRAMES:  # 中等距離（0.5-0.7秒）
				threat.level = ThreatLevel.MEDIUM
				if distance < 200:
					# 中近距離：跳躍避開
					threat.recommended_response = "jump_forward"
				else:
					# 較遠距離：先穩定防守，避免過早跳躍落地被懲罰
					if ai_player and ai_player.move_set and not ai_player.move_set.is_spmove:
						threat.recommended_response = "fireball"
					else:
						threat.recommended_response = "stand_block"
				if frame_count % 10 == 0:  # MEDIUM每10幀輸出一次
					Debug.log("[FIREBALL THREAT EVAL] Frame=%d | MEDIUM(%dF) | Dist=%.1f Y=%.1f | Response: %s" % [
						frame_count, frames_to_impact, distance, y_diff, threat.recommended_response
					])
			
			elif frames_to_impact < FIREBALL_LOW_THREAT_FRAMES:
				threat.level = ThreatLevel.LOW
				# 低威脅火球只提示防守/對波，不強制跳躍
				threat.recommended_response = "stand_block"
				if frame_count % 10 == 0:  # LOW每10幀輸出一次
					Debug.log("[FIREBALL THREAT EVAL] Frame=%d | LOW(%.1fs) | Dist=%.1f Y=%.1f | Response: %s" % [
						frame_count, frames_to_impact/LOGIC_FPS, distance, y_diff, threat.recommended_response
					])
			else:
				# 太遠的火球不進入生存層，交給戰術層繼續走位/對波。
				threat.level = ThreatLevel.NONE
				threat.recommended_response = ""
	
	return threat

func _evaluate_air_attack_threat(ai_player: Player, opponent: Player) -> ThreatInfo:
	var threat = ThreatInfo.new()
	var distance = abs(ai_player.global_position.x - opponent.global_position.x)
	
	# 空中攻擊威脅判定
	if distance < 100.0:
		threat.source = "air_attack"
		threat.level = ThreatLevel.MEDIUM
		threat.recommended_response = "stand_block"
		
		# 如果對手很接近，提升威脅等級
		if distance < 50.0:
			threat.level = ThreatLevel.HIGH
	
	return threat

func _calculate_frames_to_hit(ai_player: Player, opponent: Player, attack_type: String) -> int:
	var distance = abs(ai_player.global_position.x - opponent.global_position.x)
	
	# 使用真實 Hitbox 數據計算攻擊範圍
	var attack_range: float = 100.0
	if hitbox_cache and hitbox_cache.is_initialized:
		attack_range = hitbox_cache.get_attack_range(opponent.character_id, attack_type)
	else:
		attack_range = attack_ranges_fallback.get(attack_type, 100.0)
	
	if distance > attack_range:
		return 999
	
	var startup = startup_frames.get(attack_type, 10)
	var current_frame = _get_current_animation_frame(opponent)
	return max(0, startup - current_frame)

func _get_current_animation_frame(player: Player) -> int:
	if not player.animation_player:
		return 0
	var anim_length = player.animation_player.current_animation_length
	if anim_length <= 0:
		return 0
	var progress = player.animation_player.current_animation_position / anim_length
	return int(progress * 30)

func _get_optimal_defense(attack_type: String) -> String:
	if attack_type in ["cr_mk", "cr_mp"]:
		return "crouch_block"
	if attack_type.begins_with("jump_"):
		return "dp"
	return "stand_block"

func get_attack_range_for(opponent: Player, attack_type: String) -> float:
	if not opponent:
		return 100.0
	if hitbox_cache and hitbox_cache.is_initialized:
		return hitbox_cache.get_attack_range(opponent.character_id, attack_type)
	return attack_ranges_fallback.get(attack_type, 100.0)

func get_defense_for_attack(attack_type: String) -> String:
	return _get_optimal_defense(attack_type)
