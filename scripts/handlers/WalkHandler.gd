class_name WalkHandler extends Node

# Handles walking movement logic
var movement_node: Node
var debug_walk_blocked: bool = false  # 調試開關

func _init(movement: Node) -> void:
	movement_node = movement

func handle_walk(input_dir: int, scale_factor: float, is_special_moving: bool) -> void:
	# 【關鍵保護】被摔投時完全跳過 WalkHandler（位置由 ThrowHandler 控制）
	var is_being_thrown = FighterState.is_being_thrown_active(movement_node)
	var seat = movement_node.seat if "seat" in movement_node else "?"
	
	if is_being_thrown or FighterState.is_knockfly_active(movement_node):
		Debug.log("[WALK_HANDLER] %s: Skipping walk (is_being_thrown=%s is_knockfly=%s vel_x=%d)" % [
			seat, is_being_thrown, FighterState.is_knockfly_active(movement_node), movement_node.fixed_velocity.x
		])
		return
	
	# 🟢 【修復】在條件中也要檢查 knockback 和 corner push 狀態
	var is_in_knockback = "knockback_frames" in movement_node and movement_node.knockback_frames > 0
	var is_in_corner_push = "corner_push_frames" in movement_node and movement_node.corner_push_frames > 0
	var is_in_block_knockback = "block_knockback_frames" in movement_node and movement_node.block_knockback_frames > 0

	# Stage 2 切片 3：走路守衛收攏到 FighterState.can_walk（值等價，見 test_31）。
	# 收攏後所有「能不能走」判定都讀同一份守衛，舊版的 `is_in_knockback` 等局部
	# 變數保留給除錯輸出（`can_walk` 內部已經把它們一併考慮）。
	var can_walk: bool = FighterState.can_walk(movement_node, is_special_moving)

	if not can_walk and input_dir != 0:
		var reasons = []
		if not movement_node.is_on_floor(): reasons.append("not_on_floor")
		if FighterState.is_attacking_active(movement_node): reasons.append("is_attacking")
		if FighterState.is_dashing_active(movement_node): reasons.append("is_dashing")
		if FighterState.is_backdashing_active(movement_node): reasons.append("is_backdashing")
		if is_special_moving: reasons.append("is_special_moving")
		if FighterState.is_hit_active(movement_node): reasons.append("is_hit")
		if FighterState.is_knockfly_active(movement_node): reasons.append("is_knockfly")
		if FighterState.is_blocking_active(movement_node): reasons.append("is_blocking")
		if FighterState.is_layground_active(movement_node): reasons.append("is_layground")
		if FighterState.is_crouching_active(movement_node): reasons.append("is_crouching")
		if "has_air_attacked" in movement_node and FighterState.has_air_attacked_now(movement_node): reasons.append("has_air_attacked")
		if "is_air_attacking" in movement_node and FighterState.is_air_attacking_active(movement_node): reasons.append("is_air_attacking")
		if FighterState.is_landing_active(movement_node): reasons.append("is_landing")
		if debug_walk_blocked:
			Debug.log("[WALK BLOCKED] Seat: ", movement_node.seat if "seat" in movement_node else "?", " | Reasons: ", reasons)
	
	if can_walk:
		if input_dir != 0:
			if FighterState.is_proximity_blocking_active(movement_node) and input_dir * movement_node.facing_direction < 0:
				movement_node.fixed_velocity.x = 0
			else:
				var move_speed: float = movement_node.walk_speed if input_dir * movement_node.facing_direction > 0 else movement_node.back_speed
				movement_node.fixed_velocity.x = int(move_speed * scale_factor * input_dir)
		else:
			movement_node.fixed_velocity.x = 0
	else:
		# 檢查是否有攻擊移動激活，如果有則不清零速度
		# CRITICAL FIX: movement_node IS Player (class inheritance, not parent-child)
		# Player extends Fighter extends Movement - so movement_node already has AttackMovementHandler
		var attack_movement_handler = movement_node.get_node_or_null("AttackMovementHandler") if movement_node.has_method("get_node_or_null") else null
		var has_attack_movement = attack_movement_handler and attack_movement_handler.is_active()
		
		if not has_attack_movement and not is_in_knockback and not is_in_corner_push and not is_in_block_knockback and not (FighterState.is_jumping_active(movement_node) or FighterState.is_dashing_active(movement_node) or FighterState.is_backdashing_active(movement_node) or FighterState.is_hit_active(movement_node) or FighterState.is_knockfly_active(movement_node) or FighterState.is_blocking_active(movement_node) or movement_node.jump_delay_timer > 0 or is_special_moving or FighterState.is_layground_active(movement_node)):
			movement_node.fixed_velocity.x = 0
