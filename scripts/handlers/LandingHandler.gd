class_name LandingHandler extends RefCounted

# Handles landing mechanics for both normal jumps and knockfly states
# 【改進】支援正常著地和被擊飛著地（→layground）
var movement_node: Object

func _init(movement: Object) -> void:
	movement_node = movement

func handle_landing(input_data: Dictionary, floor_y: int, delta: float) -> void:
	# ========== 檢查著地條件 ==========
	# 【改進】條件簡化：使用統一的空中狀態檢查
	var is_airborne = FighterState.is_jumping_active(movement_node) or FighterState.is_knockfly_active(movement_node) or FighterState.is_air_reset_active(movement_node)
	var is_falling = movement_node.fixed_velocity.y >= 0
	var reached_floor = movement_node.fixed_position.y >= floor_y
	var jump_delay_passed = movement_node.jump_delay_timer <= 0
	var not_just_jumped = not movement_node.just_jumped
	
	var seat = movement_node.seat if "seat" in movement_node else "?"
	
	if not (is_airborne and is_falling and reached_floor and jump_delay_passed and not_just_jumped):
		return
	
	var move_set = movement_node.get_node_or_null("MoveSet")
	var is_spmove_active = move_set and move_set.is_spmove
	var active_move = move_set.get_active_move_name() if move_set and move_set.has_method("get_active_move_name") else "none"
	
	# 【業界標準】檢查是否在特殊招式期間
	if is_spmove_active:
		# 【除錯】詳細記錄觸發條件，幫助診斷誤觸發
		Debug.log("[LANDING_DETECTED_DURING_SPMOVE] %s | move=%s | pos_y=%d floor_y=%d | vel_y=%d | is_jumping=%s | conditions: airborne=%s falling=%s reached_floor=%s delay_passed=%s not_just_jumped=%s" % [
			seat, active_move, movement_node.fixed_position.y, floor_y, movement_node.fixed_velocity.y, FighterState.is_jumping_active(movement_node),
			is_airborne, is_falling, reached_floor, jump_delay_passed, not_just_jumped
		])
		
		# 【防護】如果速度向上（vel_y < 0），是因為PushManager推擠導致vel_y=0的誤觸發，不應重置
		# 注意：此時vel_y=0是因為PushManager在hitstop期間持續把位置snap回地面，
		# 導致重力累積使速度趨近0——實際上角色應該要上升，不應被當作著地處理
		if movement_node.fixed_velocity.y < 0:
			Debug.log("[LANDING_SPMOVE_GUARD] %s | vel_y=%d < 0，角色正在上升，跳過著地重置（防止DP跳躍被中斷）" % [
				seat, movement_node.fixed_velocity.y
			])
			return  # ← 不重置，讓角色繼續上升
		
		# 【重要】在特殊招式期間真正著地時：
		# ✅ 重置位置和速度（防止穿過地面）
		# ❌ 但NOT觸發landing動畫（animation由extended move animation包含）
		movement_node.fixed_position.y = floor_y
		movement_node.fixed_velocity.y = 0
		movement_node.is_jumping = false
		movement_node.just_jumped = false
		# 升空招 timer 已結束、靠 AIR_EXTEND 吊著 is_spmove 時：落地即結束特殊招。
		if move_set and move_set.is_spmove and move_set.current_move_state:
			var st = move_set.current_move_state
			if st.has_jumped and st.timer <= 1 and st.active_move != null:
				var active = st.active_move
				var is_air_move = false
				if active.has_method("is_caster_airborne_move"):
					is_air_move = active.is_caster_airborne_move()
				elif "caster_jump_enabled" in active:
					is_air_move = bool(active.caster_jump_enabled) or (("jump_speed" in active) and active.jump_speed != 0.0)
				elif "jump_speed" in active:
					is_air_move = active.jump_speed != 0.0
				if is_air_move and move_set.has_method("stop_special_move"):
					Debug.log("[LANDING_ENDS_SPMOVE] %s | move=%s | airborne special ends on landing" % [seat, active_move])
					move_set.stop_special_move()
		return  # ← 提早退出，不設置 is_landing = true
	
	# ========== 處理正常著地（從普通跳躍或特殊招式結束後著地） ==========
	if not FighterState.is_knockfly_active(movement_node):
		Debug.log("[LANDING_DETECT_NORMAL] %s | move=%s | is_jumping=%s" % [seat, active_move, FighterState.is_jumping_active(movement_node)])
		_handle_normal_landing(input_data, floor_y, delta)
		return
	
	# ========== 處理被擊飛後著地（knockfly → layground） ==========
	# 【注意】實際轉換由 KnockflyHandler 負責，此處只確保不觸發landing動畫
	if FighterState.is_knockfly_active(movement_node):
		# knockfly狀態由KnockflyHandler管理，此處不做任何操作
		return

func _handle_normal_landing(input_data: Dictionary, floor_y: int, delta: float) -> void:
	"""Handle landing from regular jump or completed DP/special move
	
	著地處理流程（修復後規則）：
	1. 重置位置和速度
	2. 清除jump狀態
	3. 【關鍵】若著地當下已有玩家輸入 → 直接跳過landing動畫與鎖定（零硬直），
	   讓後續handler（walk/jump/attack/dash）在同一幀即處理輸入。
	4. 否則進入landing狀態：2幀強制鎖定後由checkpoint決定後續
	   - 仍然無輸入 → 播放完整landing動畫（landing_duration 換算的幀數）
	   - 有輸入 → 中斷landing，進入輸入狀態
	5. 播放著地煙霧粒子（視覺回饋不論是否跳過動畫都會播放）
	6. 更新動畫狀態
	"""
	
	var seat = movement_node.seat if "seat" in movement_node else "?"
	var move_set = movement_node.get_node_or_null("MoveSet")
	var active_move = move_set.get_active_move_name() if move_set and move_set.has_method("get_active_move_name") else "none"
	
	# 【重要】重置位置到正確的floor_y
	movement_node.fixed_position.y = floor_y
	movement_node.fixed_velocity.y = 0
	movement_node.is_jumping = false
	movement_node.just_jumped = false  # 【關鍵】立即清除 just_jumped，防止新跳躍在著地期間覆蓋狀態
	
	# 【著地時停止水平移動】確保著地後不會繼續滑動
	var pre_clear_vel_x = movement_node.fixed_velocity.x
	if pre_clear_vel_x != 0:
		Debug.log("[LANDING HANDLER] %s: About to clear vel_x=%d, is_knockfly=%s" % [seat, pre_clear_vel_x, FighterState.is_knockfly_active(movement_node)])
	movement_node.fixed_velocity.x = 0
	
	# 重置相關狀態
	movement_node.neutral_timer = 0
	movement_node.pending_dash_dir = 0
	movement_node.last_input_dir = 0
	movement_node.landing_facing_lock = false
	movement_node.jump_delay_timer = 0  # 【關鍵】清除跳躍延遲，準備下一次跳躍
	
	# 【關鍵修正】著地瞬間若玩家已有輸入，直接跳過 landing 動畫與鎖定時間。
	# 否則即使視覺上被中斷，仍會殘留 ~2 幀的鎖（硬直），違反「輸入中斷 = 零等待」的預期。
	# 物理狀態（位置、速度、旗標）已在上方重置完畢，此處只需要決定是否進入 landing 狀態。
	#
	# 判定統一走 TimeFrames.has_actionable_input()（回傳 bool，鍵名清單只有一份）。
	# 原本這裡展開成一長串 `input_data.get(...) or ...` 並用 `:=` 推導，
	# 但 Dictionary.get() 是 Variant，or 鏈也是 Variant → GDScript 無法推導型別，
	# 腳本會編譯失敗。
	var has_immediate_input: bool = TimeFrames.has_actionable_input(input_data)
	
	if has_immediate_input:
		Debug.log("[LANDING_INTERRUPT_INSTANT] %s: input detected at landing moment — skipping landing animation AND lock (no stun)" % seat)
		# 不設 is_landing / landing_lock_frames：直接讓後續 handler 在同一幀處理輸入。
		# 仍需清除 air-attack 殘留旗標（避免觸發 _physics_process 裡的 air-attack landing 分支）。
		if "is_air_attacking" in movement_node:
			movement_node.is_air_attacking = false
		if "has_air_attacked" in movement_node:
			movement_node.has_air_attacked = false
		# 恢復 animation tree（可能因上次 landing 被停掉），讓這一幀的動畫更新正確走到新狀態。
		if movement_node.animation_tree and not movement_node.animation_tree.active:
			movement_node.animation_tree.active = true
		# 著地特效在輸入中斷 landing 動畫時也要保留。
		movement_node.spawn_landing_smoke()
		# 【推擠系統】處理著地時的pushbox碰撞
		var push_manager2 = movement_node.get_tree().get_first_node_in_group("push_manager") if movement_node.get_tree() else null
		if push_manager2:
			push_manager2._physics_process(delta)
		return
	
	# 【新規則】無輸入時才播放 landing 動畫（2幀強制 → checkpoint 決定後續）
	movement_node.landing_lock_frames = TimeFrames.LANDING_FORCED_LOCK_FRAMES
	movement_node._landing_checkpoint_executed = false  # 【新增】重置checkpoint執行標記
	movement_node._landing_forced_frames = 0  # 【新增】重置強制幀數計數器
	# 【面向規則】著地「開始」時**不**更新面向。
	#
	# 越過對手（cross-up）後，正確的翻面時機是「著地動畫播完、著地鎖歸零」那一刻
	# ——由 TimerHandler 在 landing_lock_frames 歸零時統一執行（見 TimerHandler
	# 收尾段的 update_facing_direction()）。這裡原本呼叫 force_update_facing_direction()
	# 會**繞過**所有鎖（ignore_locks=true），讓角色在著地流程一開始（甚至在
	# 觸地判定與畫面更新之間）就翻面，看起來像「人還沒落地就已經轉身」。
	#
	# 注意：landing_facing_lock 在上面已被清成 false，面向在著地期間改由
	# `is_landing and landing_lock_frames > 0`（FacingHandler 的 is_landing_state）
	# 這個鎖擋住，直到著地結束。
	
	Debug.log("[LANDING_START] %s: is_landing=true, lock=%df, checkpoint_reset" % [seat, movement_node.landing_lock_frames])
	
	# 著地煙霧固定生成在落地當下的位置，不會跟著角色移動。
	movement_node.spawn_landing_smoke()
	
	# 【重點】保存landing timer，然後更新動畫狀態，再恢復timer
	var saved_landing_frames = movement_node.landing_lock_frames
	
	# 更新動畫狀態以觸發landing動畫
	movement_node._update_animation_state(input_data.input_dir, input_data.crouch_pressed)
	
	# 恢復landing狀態（防止被其他狀態覆蓋）
	movement_node.landing_lock_frames = saved_landing_frames
	
	# 【推擠系統】處理著地時的pushbox碰撞
	var push_manager = movement_node.get_tree().get_first_node_in_group("push_manager") if movement_node.get_tree() else null
	if push_manager:
		push_manager._physics_process(delta)
