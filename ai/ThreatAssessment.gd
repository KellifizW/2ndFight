class_name ThreatAssessment extends Node

enum ThreatLevel { NONE, LOW, MEDIUM, HIGH, CRITICAL }

class ThreatInfo:
	var level: ThreatLevel = ThreatLevel.NONE
	var source: String = ""
	var frames_until_hit: int = 999
	var recommended_response: String = ""

var tracked_projectiles: Array = []
var projectile_check_timer: float = 0.0
const PROJECTILE_CHECK_INTERVAL: float = 0.15

@export var enable_projectile_cache: bool = true

var hitbox_cache: HitboxCache = null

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

@export var debug_mode: bool = false

func bind_hitbox_cache(cache: HitboxCache) -> void:
	hitbox_cache = cache

func _process(delta: float) -> void:
	if enable_projectile_cache and projectile_check_timer > 0:
		projectile_check_timer -= delta

func evaluate_threats(match_snap: AIMatchSnapshot) -> ThreatInfo:
	var threat = ThreatInfo.new()
	if match_snap == null or match_snap.self_fighter == null or match_snap.opponent == null:
		return threat

	var ai_player: AIFighterSnapshot = match_snap.self_fighter
	var opponent: AIFighterSnapshot = match_snap.opponent

	if opponent.is_attacking or opponent.is_spmove:
		var attack_threat = _evaluate_attack_threat(ai_player, opponent)
		if attack_threat.level > threat.level:
			threat = attack_threat

	var projectile_threat = _evaluate_projectile_threat(ai_player, match_snap.projectiles)
	if projectile_threat.level > threat.level:
		threat = projectile_threat

	if not opponent.is_on_floor() and opponent.is_air_attacking:
		var air_threat = _evaluate_air_attack_threat(ai_player, opponent)
		if air_threat.level > threat.level:
			threat = air_threat

	return threat

func _evaluate_attack_threat(ai_player: AIFighterSnapshot, opponent: AIFighterSnapshot) -> ThreatInfo:
	var threat = ThreatInfo.new()
	var attack_type = opponent.attack_type if opponent.attack_type != "" else "st_mp"
	threat.source = attack_type

	var distance = abs(ai_player.global_position.x - opponent.global_position.x)

	var attack_range: float = 100.0
	var has_hitbox_collision: bool = false

	if hitbox_cache and hitbox_cache.is_initialized:
		attack_range = hitbox_cache.get_attack_range(opponent.character_id, attack_type)
		if attack_range < 30.0 and attack_ranges_fallback.has(attack_type):
			attack_range = attack_ranges_fallback[attack_type]

		var opponent_facing = opponent.facing_direction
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
		attack_range = attack_ranges_fallback.get(attack_type, 100.0)

	if has_hitbox_collision:
		threat.level = ThreatLevel.CRITICAL
		threat.frames_until_hit = 0
		threat.recommended_response = _get_optimal_defense(attack_type)

		if debug_mode:
			Debug.log("  🚨 威脅等級: CRITICAL (Hitbox 碰撞)")

		return threat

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

func _evaluate_projectile_threat(ai_player: AIFighterSnapshot, projectiles: Array) -> ThreatInfo:
	var threat = ThreatInfo.new()
	tracked_projectiles = projectiles

	for proj_var in tracked_projectiles:
		var proj: Dictionary = proj_var as Dictionary
		var proj_owner_id: String = str(proj.get("owner_character_id", ""))
		if proj_owner_id == ai_player.character_id:
			continue

		var is_active: bool = bool(proj.get("is_active", true))
		if not is_active:
			continue

		var proj_pos: Vector2 = proj.get("global_position", Vector2.ZERO)
		var distance = abs(proj_pos.x - ai_player.global_position.x)
		var velocity: Vector2 = proj.get("velocity", Vector2(300, 0))
		var speed_value: float = float(proj.get("speed", 800.0))

		var actual_speed = speed_value if velocity.x == 0 else abs(velocity.x)
		var frames_to_impact = int((distance / actual_speed) * LOGIC_FPS) if actual_speed > 0 else 999

		var proj_direction = proj.get("direction", 1)
		var relative_dir = sign(ai_player.global_position.x - proj_pos.x)

		var frame_count = Engine.get_physics_frames()
		if frame_count % 5 == 0:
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
				proj_pos.x,
				proj_pos.y,
				ai_player.global_position.x,
				ai_player.global_position.y,
				abs(proj_pos.y - ai_player.global_position.y)
			])
			Debug.log("  🎯 Velocity: %s | Speed: %.1f (from proj)" % [velocity, speed_value])

		if proj_direction != relative_dir:
			continue

		if frames_to_impact < threat.frames_until_hit:
			threat.frames_until_hit = frames_to_impact
			threat.source = "fireball"

			var y_diff = abs(proj_pos.y - ai_player.global_position.y)

			if frames_to_impact < FIREBALL_CLOSE_BLOCK_FRAMES:
				threat.level = ThreatLevel.CRITICAL
				threat.recommended_response = "stand_block"
				if frame_count % 5 == 0:
					Debug.log("[FIREBALL THREAT EVAL] Frame=%d | CRITICAL(<%dF) | Dist=%.1f Y=%.1f | Response: %s" % [
						frame_count, frames_to_impact, distance, y_diff, threat.recommended_response
					])

			elif frames_to_impact < FIREBALL_REACTION_FRAMES:
				threat.level = ThreatLevel.HIGH
				if distance < 150:
					threat.recommended_response = "stand_block"
				elif distance < 280:
					threat.recommended_response = "jump_forward"
				else:
					threat.recommended_response = "jump_neutral"
				if frame_count % 10 == 0:
					Debug.log("[FIREBALL THREAT EVAL] Frame=%d | HIGH(%dF) | Dist=%.1f Y=%.1f | Response: %s" % [
						frame_count, frames_to_impact, distance, y_diff, threat.recommended_response
					])

			elif frames_to_impact < FIREBALL_JUMP_WINDOW_FRAMES:
				threat.level = ThreatLevel.MEDIUM
				if distance < 200:
					threat.recommended_response = "jump_forward"
				else:
					if ai_player and not ai_player.is_spmove:
						threat.recommended_response = "fireball"
					else:
						threat.recommended_response = "stand_block"
				if frame_count % 10 == 0:
					Debug.log("[FIREBALL THREAT EVAL] Frame=%d | MEDIUM(%dF) | Dist=%.1f Y=%.1f | Response: %s" % [
						frame_count, frames_to_impact, distance, y_diff, threat.recommended_response
					])

			elif frames_to_impact < FIREBALL_LOW_THREAT_FRAMES:
				threat.level = ThreatLevel.LOW
				threat.recommended_response = "stand_block"
				if frame_count % 10 == 0:
					Debug.log("[FIREBALL THREAT EVAL] Frame=%d | LOW(%.1fs) | Dist=%.1f Y=%.1f | Response: %s" % [
						frame_count, frames_to_impact / LOGIC_FPS, distance, y_diff, threat.recommended_response
					])
			else:
				threat.level = ThreatLevel.NONE
				threat.recommended_response = ""

	return threat

func _evaluate_air_attack_threat(ai_player: AIFighterSnapshot, opponent: AIFighterSnapshot) -> ThreatInfo:
	var threat = ThreatInfo.new()
	var distance = abs(ai_player.global_position.x - opponent.global_position.x)

	if distance < 100.0:
		threat.source = "air_attack"
		threat.level = ThreatLevel.MEDIUM
		threat.recommended_response = "stand_block"

		if distance < 50.0:
			threat.level = ThreatLevel.HIGH

	return threat

func _calculate_frames_to_hit(ai_player: AIFighterSnapshot, opponent: AIFighterSnapshot, attack_type: String) -> int:
	var distance = abs(ai_player.global_position.x - opponent.global_position.x)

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

func _get_current_animation_frame(player: AIFighterSnapshot) -> int:
	if player == null or player.length_logic_frames <= 0.0:
		return 0
	var progress = player.logic_frame / player.length_logic_frames
	return int(progress * 30)

func _get_optimal_defense(attack_type: String) -> String:
	if attack_type in ["cr_mk", "cr_mp"]:
		return "crouch_block"
	if attack_type.begins_with("jump_"):
		return "dp"
	return "stand_block"

func get_attack_range_for(opponent: AIFighterSnapshot, attack_type: String) -> float:
	if opponent == null:
		return 100.0
	if hitbox_cache and hitbox_cache.is_initialized:
		return hitbox_cache.get_attack_range(opponent.character_id, attack_type)
	return attack_ranges_fallback.get(attack_type, 100.0)

func get_defense_for_attack(attack_type: String) -> String:
	return _get_optimal_defense(attack_type)
