# PlayerController.gd（完全修正版：支援新 seat 系統 + 移除 player_id 依賴）

class_name PlayerController extends Node

# 移除舊的 player_id，改用 seat 來決定輸入後綴
# seat 會由 Player.gd 在 _ready() 時設定（"player_a" 或 "player_b"）
var player_seat: String = "player_a"  # 預設值，Player 會覆蓋它

# Input Buffer System
var input_buffer: InputBuffer = null

# Dash / Backdash 雙擊偵測變數
var last_input_dir: int = 0
# Stage 1：雙擊窗口改為 int 物理幀（tick 制，每個 _physics_process -1）。
# 舊版是 float 秒並在 _process 以真實渲染 delta 倒數 —— 窗口長度依賴渲染幀率
# 與 Engine.time_scale（hitstop 會被拉長 50×），headless/測試環境下不可復現。
# 0.3s @120Hz = 36 物理幀，與 DashHandler 的 neutral_timer 窗口種子同源同值。
var double_tap_frames: int = 0
const DOUBLE_TAP_WINDOW_SECONDS: float = 0.3  # 設計者秒數種子（只在邊界轉換一次）

# 【NEW】Throw detection with lenient timing window
const THROW_DETECTION_WINDOW: int = 3  # 3 frames @ 120 FPS = 25ms window
var throw_lp_frame: int = -1  # Frame when LP was pressed (-1 = not pressed)
var throw_lk_frame: int = -1  # Frame when LK was pressed (-1 = not pressed)
var current_physics_frame: int = 0  # Track current frame for throw window

func _ready() -> void:
	# Initialize input buffer
	input_buffer = InputBuffer.new()
	add_child(input_buffer)

func _physics_process(_delta: float) -> void:
	# Skip input recording for AI-controlled players
	var player_node = get_parent()
	if player_node and player_node is Player and player_node.is_ai_controlled:
		return
	
	# Record button presses into buffer. Device state comes from InputSampler
	# so keyboard, touch, and test action_press share one mapping.
	var sample: Dictionary = InputSampler.sample_device(player_seat)
	current_physics_frame = Engine.get_physics_frames()
	
	# 【重要】LP+LK 同時/近似 → throw，否則逐個記錄
	var _atk_btns := ["st_lp", "st_mp", "st_hp", "st_lk", "st_mk", "st_hk"]
	var _just := {}
	for btn in _atk_btns:
		_just[btn] = InputSampler.just_flag(sample, btn)
	
	# 【NEW】Track LP/LK presses for throw window detection
	var lp_just = _just["st_lp"]
	var lk_just = _just["st_lk"]
	
	if lp_just:
		throw_lp_frame = current_physics_frame
		Debug.log("[THROW TRACKING] LP pressed at frame=%d" % throw_lp_frame)
	if lk_just:
		throw_lk_frame = current_physics_frame
		Debug.log("[THROW TRACKING] LK pressed at frame=%d" % throw_lk_frame)
	
	# 【NEW】Check if LP and LK are within throw window (both pressed within 3 frames)
	var throw_detected = false
	if throw_lp_frame >= 0 and throw_lk_frame >= 0:
		var frame_diff = abs(throw_lp_frame - throw_lk_frame)
		if frame_diff <= THROW_DETECTION_WINDOW:
			throw_detected = true
			Debug.log("[THROW DETECTED] 🎯 LP(frame=%d) + LK(frame=%d) | diff=%d frames (within window=%d)" % [
				throw_lp_frame, throw_lk_frame, frame_diff, THROW_DETECTION_WINDOW
			])
			# Reset tracking after throwing
			throw_lp_frame = -1
			throw_lk_frame = -1
	
	# 【DEBUG】Show tracking state
	if lp_just or lk_just:
		Debug.log("[INPUT DEBUG] Frame=%d Seat=%s | st_lp_just=%s(tracked_at=%d) st_lk_just=%s(tracked_at=%d) | throw_detected=%s" % [
			current_physics_frame, player_seat,
			lp_just, throw_lp_frame, lk_just, throw_lk_frame, throw_detected
		])
	
	if throw_detected:
		# 【NEW】立即中斷st_lp/st_lk動畫（1F內優先級最高）
		var player = player_node as Player
		if player and FighterState.is_attacking_active(player) and player.attack_type in ["st_lp", "st_lk"]:
			Debug.log("[THROW INTERRUPT IMMEDIATE] Frame=%d | 打斷 '%s' → 執行 throw (diff <= %dF)" % [
				current_physics_frame, player.attack_type, THROW_DETECTION_WINDOW
			])
			# 強制停止當前攻擊
			player.stop_attack_for_throw()
		
		input_buffer.record_input("throw")
		Debug.log("[INPUT THROW DETECTED] ✅ Frame=%d Seat=%s | LP + LK within %d-frame window → 'throw' buffered" % [
			current_physics_frame, player_seat, THROW_DETECTION_WINDOW
		])
	else:
		for btn in _atk_btns:
			if _just[btn]:
				input_buffer.record_input(btn)
				if lp_just or lk_just:  # 【DEBUG】Show individual button recorded
					Debug.log("[INPUT SEPARATE] Frame=%d Seat=%s | Individual '%s' recorded (throw not detected)" % [
						current_physics_frame, player_seat, btn
					])
	
	# 【NEW】Don't let old tracking data persist: reset if too old (10-frame window)
	if throw_lp_frame >= 0 and current_physics_frame - throw_lp_frame > 10:
		throw_lp_frame = -1
	if throw_lk_frame >= 0 and current_physics_frame - throw_lk_frame > 10:
		throw_lk_frame = -1
	if InputSampler.just_flag(sample, "jump"):
		input_buffer.record_input("jump")
	if InputSampler.just_flag(sample, "spmove1"):
		input_buffer.record_input("spmove1")
	if InputSampler.just_flag(sample, "spmove2"):
		input_buffer.record_input("spmove2")
	if InputSampler.just_flag(sample, "spmove3"):
		input_buffer.record_input("spmove3")
	if InputSampler.just_flag(sample, "super"):
		input_buffer.record_input("super")
	
	# Check for special move inputs via InputManager
	var input_manager = player_node.get_node_or_null("InputManager")
	if input_manager and input_manager.has_method("detect_special_move"):
		var detected_special = input_manager.detect_special_move()
		if detected_special != "":
			# Record the detected special move into buffer
			input_buffer.record_input(detected_special)
			# print("[PlayerController] Detected and buffered special move: %s" % detected_special)

	# Stage 1：雙擊窗口每個物理幀 -1，取代舊版在 _process 以真實渲染 delta 倒數。
	# 遞減發生在本 tick 輸入已被 Player._physics_process 讀取之後（子節點晚於父節點），
	# 視窗涵蓋「首次點按起算 36 個物理 tick」。
	if double_tap_frames > 0:
		double_tap_frames -= 1
		if double_tap_frames <= 0:
			double_tap_frames = 0
			last_input_dir = 0

func get_input_data() -> Dictionary:
	# 根據 seat 決定輸入動作後綴
	# 建議你在 Project Settings → Input Map 中建立兩組動作：
	#   move_right, move_left, jump, crouch, st_mp, st_mk, spmove1, spmove2, spmove3, super
	#   move_right_p2, move_left_p2, jump_p2, crouch_p2, ...（第二玩家用）
	var sample: Dictionary = InputSampler.sample_device(player_seat)
	
	# 基本移動輸入
	var move_right = InputSampler.held_flag(sample, "move_right")
	var move_left  = InputSampler.held_flag(sample, "move_left")
	
	# 跳躍改為持續按住即可觸發（落地後會立刻再跳）
	var jump_action = InputSampler.held_flag(sample, "jump")
	
	# Also check buffered jump input
	var jump_buffered = input_buffer.is_input_buffered("jump")
	
	# 蹲下保持 pressed
	var crouch_action = InputSampler.held_flag(sample, "crouch")
	
	var dir_x: int = 0
	if move_right and not move_left:  
		dir_x = 1
	elif move_left and not move_right:  
		dir_x = -1
	
	var input_dir: int = dir_x
	var crouch_pressed: bool = crouch_action
	var jump_pressed: bool = jump_action or jump_buffered  # Combine held + buffered jump
	
	# Dash / Backdash 偵測
	var dash_pressed: bool = false
	var backdash_pressed: bool = false
	
	if input_dir != 0:
		# 判斷是否為雙擊（方向相同且在時間窗口內）
		if input_dir == last_input_dir and double_tap_frames > 0:
			# 取得角色目前面對方向（從父節點取得）
			var facing: float = get_parent().facing_direction if get_parent() and "facing_direction" in get_parent() else 1.0
			if input_dir * facing > 0:
				dash_pressed = true      # 前衝
			else:
				backdash_pressed = true  # 後衝
			# 觸發後立即重置，避免同一雙擊重複觸發
			double_tap_frames = 0
			last_input_dir = 0
		else:
			# 開始或更新雙擊計時（秒種子 → 物理幀，唯一轉換邊界）
			last_input_dir = input_dir
			double_tap_frames = Movement.seconds_to_frames_nearest(DOUBLE_TAP_WINDOW_SECONDS)
	
	# 攻擊按鍵 - Check buffered inputs (don't consume yet, let player.gd decide)
	var st_lp_pressed = input_buffer.is_input_buffered("st_lp")
	var st_mp_pressed = input_buffer.is_input_buffered("st_mp")
	var st_hp_pressed = input_buffer.is_input_buffered("st_hp")
	var st_lk_pressed = input_buffer.is_input_buffered("st_lk")
	var st_mk_pressed = input_buffer.is_input_buffered("st_mk")
	var st_hk_pressed = input_buffer.is_input_buffered("st_hk")
	var throw_pressed = input_buffer.is_input_buffered("throw")
	
	# 【DEBUG】顯示當前 buffer 中的按鍵狀態
	if st_lp_pressed or st_lk_pressed or throw_pressed:
		Debug.vlog("[BUFFER STATUS] Frame=%d Seat=%s | LP_buffered=%s LK_buffered=%s THROW_buffered=%s" % [
			Engine.get_physics_frames(), player_seat, st_lp_pressed, st_lk_pressed, throw_pressed
		])
	var spm1_pressed  = input_buffer.is_input_buffered("spmove1")
	var spm2_pressed  = input_buffer.is_input_buffered("spmove2")
	var spm3_pressed  = input_buffer.is_input_buffered("spmove3")
	var super_pressed = input_buffer.is_input_buffered("super")
	var dp_pressed    = false
	# 🔴 【WOO 新招】214K / 623K 標誌（由 buffer 偵測結果設置）
	var sp214k_pressed = false
	var sp623k_pressed = false
	# === 檢查 buffer 中的特殊招式（優先級最高）===
	var fireball_buffered = input_buffer.is_input_buffered("fireball")
	var fireballL_buffered = input_buffer.is_input_buffered("fireballL")
	var fireballM_buffered = input_buffer.is_input_buffered("fireballM")
	var fireballH_buffered = input_buffer.is_input_buffered("fireballH")
	var powerkk_buffered = input_buffer.is_input_buffered("powerkk")
	var spnk_buffered = input_buffer.is_input_buffered("spnk")
	var hdk_buffered = input_buffer.is_input_buffered("hdk")
	# 🔴 FIX: detect_special_move() buffers "dpM"/"dpH"/"dpL", not just "dp"
	var dp_buffered = (input_buffer.is_input_buffered("dp") or
		input_buffer.is_input_buffered("dpL") or
		input_buffer.is_input_buffered("dpM") or
		input_buffer.is_input_buffered("dpH"))
	
	# 🔴 【新增 100p 檢查】CRUCIAL: 100p must be checked and buffered
	var move_100p_buffered = input_buffer.is_input_buffered("100p")
	
	# 🔴 【WOO 新招】214K / 623K（214/623 + 任意腳）檢查
	var sp214k_buffered = input_buffer.is_input_buffered("214K")
	var sp623k_buffered = input_buffer.is_input_buffered("623K")
	
	# DEBUG: 每幀顯示 100p buffer 狀態
	if move_100p_buffered:
		Debug.vlog("[PlayerController Buffer] ✅ 100p FOUND in buffer! Setting 100p_pressed")
	
	# 如果 buffer 中有特殊招式，設置對應的標誌
	if fireball_buffered:
		spm2_pressed = true
		st_mp_pressed = false  # 防止同時觸發普通攻擊
	if fireballL_buffered:
		st_lp_pressed = false
	if fireballM_buffered:
		st_mp_pressed = false
	if fireballH_buffered:
		st_hp_pressed = false
	if powerkk_buffered:
		spm1_pressed = true
		st_mp_pressed = false
	if spnk_buffered:
		spm1_pressed = true
		st_mk_pressed = false
	if hdk_buffered:
		spm3_pressed = true
		st_mk_pressed = false
	if dp_buffered:
		dp_pressed = true
		st_mp_pressed = false
		st_lp_pressed = false
		st_hp_pressed = false
	if sp214k_buffered:
		sp214k_pressed = true
		st_lk_pressed = false  # 清除腳按鈕，防止同時觸發普通攻擊
		st_mk_pressed = false
		st_hk_pressed = false
	if sp623k_buffered:
		sp623k_pressed = true
		st_lk_pressed = false
		st_mk_pressed = false
		st_hk_pressed = false
	
	# 🔴 【新增】Handle 100p buffered input (DAV only, multi-hit punch)
	if move_100p_buffered:
		Debug.log("[PlayerController] 100p moving to spm3_pressed (or creating new flag for MoveSet handling)")
		# Note: 100p needs special handling since it's not in spm1/spm2/spm3
		st_mk_pressed = false  # Clear MK to prevent normal attack
	
	
	var character_id: String = get_parent().character_id if get_parent() and "character_id" in get_parent() else "UNKNOWN"

	# DAV 的 spmove3 快捷鍵觸發 DP
	if character_id == "DAV" and spm3_pressed:
		dp_pressed = true

	# 攻擊優先級（已移除 player_id 判斷，改用 character_id）
	# Stage 4：抽成 static helper，AI 路徑（Player.get_input() 的 AI merge）共用。
	# 舊路徑只用在本 controller 內；新增路徑讓 AI 的 get_ai_input() 即使沒帶
	# `attack_type`，下遊的 Player.get_input() 也能補上正確的值。
	var attack_type = resolve_attack_type({
		"throw_pressed": throw_pressed,
		"super_pressed": super_pressed,
		"spm1_pressed": spm1_pressed,
		"spm2_pressed": spm2_pressed,
		"spm3_pressed": spm3_pressed,
		"dp_pressed": dp_pressed,
		"sp214k_pressed": sp214k_pressed,
		"sp623k_pressed": sp623k_pressed,
		"fireballL_pressed": fireballL_buffered,
		"fireballM_pressed": fireballM_buffered,
		"fireballH_pressed": fireballH_buffered,
		"st_hp_pressed": st_hp_pressed,
		"st_mp_pressed": st_mp_pressed,
		"st_lp_pressed": st_lp_pressed,
		"st_hk_pressed": st_hk_pressed,
		"st_mk_pressed": st_mk_pressed,
		"st_lk_pressed": st_lk_pressed,
		"character_id": character_id,
	})

	# 【DEBUG】詳細顯示攻擊優先級決策
	if attack_type != "none" and (throw_pressed or st_lp_pressed or st_lk_pressed):
		Debug.vlog("[ATTACK PRIORITY] Frame=%d Seat=%s | throw_pressed=%s st_lp=%s st_lk=%s | SELECTED: '%s'" % [
			Engine.get_physics_frames(), player_seat, throw_pressed, st_lp_pressed, st_lk_pressed, attack_type
		])
	

	
	var frame := InputFrame.from_dict({
		"input_dir": input_dir,
		"crouch_pressed": crouch_pressed,
		"jump_pressed": jump_pressed,
		"st_lp_pressed": st_lp_pressed,
		"st_mp_pressed": st_mp_pressed,
		"st_hp_pressed": st_hp_pressed,
		"st_lk_pressed": st_lk_pressed,
		"st_mk_pressed": st_mk_pressed,
		"st_hk_pressed": st_hk_pressed,
		"throw_pressed": throw_pressed,
		"attack_type": attack_type,
		# 帶進字典讓下游（test_32 的 resolve_attack_type 對照重算、AI merge
		# 路徑）拿到與決策當下相同的 character_id，否則重算會退回 UNKNOWN，
		# 把 DAV/DEN 的 spm1/spm3 特殊招誤判成普通拳腳。
		"character_id": character_id,
		"spm1_pressed": spm1_pressed,
		"spm2_pressed": spm2_pressed,
		"fireballL_pressed": fireballL_buffered,
		"fireballM_pressed": fireballM_buffered,
		"fireballH_pressed": fireballH_buffered,
		"spm3_pressed": spm3_pressed,
		"super_pressed": super_pressed,
		"dp_pressed": dp_pressed,
		"sp214k_pressed": sp214k_pressed,
		"sp623k_pressed": sp623k_pressed,
		"dash_pressed": dash_pressed,
		"backdash_pressed": backdash_pressed,
		"100p_pressed": move_100p_buffered  # 🔴 【新增】 Return 100p flag to MoveSet
	})
	return frame.to_dict()

# Helper method for player to consume inputs
func consume_button_input(button_name: String) -> bool:
	if input_buffer:
		return input_buffer.consume_input(button_name)
	return false

# Clear buffer on certain states (getting hit, etc)
func clear_buffer() -> void:
	if input_buffer:
		input_buffer.clear_all()

## Stage 4 收攏：把 PlayerController.get_input_data() 內聯展開的 17 行攻擊優先級
## 抽成 static helper，AI 路徑（Player.get_input() 的 ai_input.merge）可以共用。
##
## 之前 AI 的 _neutral_input() / _compute_ai_input() 完全沒帶 `attack_type`，
## 所以 `check_cancel(input_data.attack_type, ...)` 對 CPU 永遠是 "none"，
## 命中確認取消（hit-confirm cancel）對 AI 角色失效 —— 這是 Stage 2 切片 2
## 披露的 finding #3。現在由 Player.get_input() 在合併 AI 輸入後呼叫本函式補上
## `attack_type` 鍵，讓兩條輸入路徑在「cancel 看了什麼」這件事上對齊。
##
## 接受的字典是 _compute_attack_type 邏輯所需的扁平鍵集合 —— 這樣它對人類
## 輸入（PlayerController.get_input_data() 已構造好）和 AI 輸入（get_ai_input()
## 散落設定 spm1_pressed / st_mp_pressed 等）都適用。
static func resolve_attack_type(d: Dictionary) -> String:
	var character_id: String = str(d.get("character_id", "UNKNOWN"))
	var throw_pressed: bool = bool(d.get("throw_pressed", false))
	var super_pressed: bool = bool(d.get("super_pressed", false))
	var spm1_pressed: bool = bool(d.get("spm1_pressed", false))
	var spm2_pressed: bool = bool(d.get("spm2_pressed", false))
	var spm3_pressed: bool = bool(d.get("spm3_pressed", false))
	var dp_pressed: bool = bool(d.get("dp_pressed", false))
	var sp214k_pressed: bool = bool(d.get("sp214k_pressed", false))
	var sp623k_pressed: bool = bool(d.get("sp623k_pressed", false))
	var fireballL_pressed: bool = bool(d.get("fireballL_pressed", false))
	var fireballM_pressed: bool = bool(d.get("fireballM_pressed", false))
	var fireballH_pressed: bool = bool(d.get("fireballH_pressed", false))
	var st_hp_pressed: bool = bool(d.get("st_hp_pressed", false))
	var st_mp_pressed: bool = bool(d.get("st_mp_pressed", false))
	var st_lp_pressed: bool = bool(d.get("st_lp_pressed", false))
	var st_hk_pressed: bool = bool(d.get("st_hk_pressed", false))
	var st_mk_pressed: bool = bool(d.get("st_mk_pressed", false))
	var st_lk_pressed: bool = bool(d.get("st_lk_pressed", false))

	# DAV 的 spmove3 快捷鍵觸發 DP
	if character_id == "DAV" and spm3_pressed:
		dp_pressed = true

	# 攻擊優先級（已移除 player_id 判斷，改用 character_id）
	if throw_pressed: return "throw"  # 摔投優先級最高
	if super_pressed: return "super"
	if spm1_pressed and character_id == "DAV": return "powerkk"
	if dp_pressed and character_id == "DAV": return "dp"
	if spm1_pressed and character_id == "DEN": return "spnk"
	if spm3_pressed and character_id == "DEN": return "hdk"
	# 🔴 【WOO 一鍵招式】spmove1 → 214K、spmove3 → 623K（與 DAV/DEN 的快捷鍵分流對齊）
	if spm1_pressed and character_id == "WOO": return "214K"
	if spm3_pressed and character_id == "WOO": return "623K"
	if fireballL_pressed: return "fireballL"
	if fireballM_pressed: return "fireballM"
	if fireballH_pressed: return "fireballH"
	if spm2_pressed: return "fireball"
	if sp623k_pressed: return "623K"
	if sp214k_pressed: return "214K"
	if st_hp_pressed: return "st_hp"
	if st_mp_pressed: return "st_mp"
	if st_lp_pressed: return "st_lp"
	if st_hk_pressed: return "st_hk"
	if st_mk_pressed: return "st_mk"
	if st_lk_pressed: return "st_lk"
	return "none"
