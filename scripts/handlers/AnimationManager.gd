class_name AnimationManager extends RefCounted

# Handles animation state management and updates
var movement_node: Object
# 🟢 去重: 追蹤最後一次打印的狀態轉換，避免重複
var last_printed_transition: String = ""

func _init(movement: Object) -> void:
	movement_node = movement

func set_animation_conditions(_target_state: String, _on_floor: bool, _crouch_input: bool) -> void:
	# C2: AnimationTree inactive; conditions drive nothing.
	pass


## Stage 2 切片 6 之前的舊判定鏈（已刪除）。保留這段說明是因為它解釋了
## 為什麼「刪掉一大段看起來在用的程式碼」是安全的：
## 所有角色場景掛的都是 player.gd，而 Player._compute_target_state() 會先
## 攔截 layground / knockfly / wakeup / hit / spmove / blocking / landing /
## 空中八段，所以本檔原本重寫的那八段**永遠跑不到**（順序甚至與 Player 不同，
## 正說明沒人同步過它們）。統一後的順序 = 兩份抄本合成後實際生效的順序，
## 由 ci/verify_animation_chain.py（18,874,368 組合）與 test_40 逐幀釘住。
func compute_target_state(_dir_x: float, crouch_input: bool, on_floor: bool, anim_jump_dir: float) -> String:
	# ── Stage 2 切片 6：判定鏈本身已搬到 FighterState.animation_for() ──
	# 這裡只剩「播放層」該做的兩件事：拿到目標動畫名，以及執行兩個
	# 與判定無關的副作用（蹲下轉場、著地診斷日誌）。
	# 判定鏈為什麼要搬走、以及舊的兩份抄本差在哪，見 FighterState.animation_for。
	var target_state: String = FighterState.animation_for(
		movement_node, crouch_input, on_floor, anim_jump_dir)

	# 副作用 1：第一次進入蹲姿時排一次 cr_down 轉場（舊鏈內聯在 crouch 分支裡）。
	# 「cr_idle」只會由那個分支產生，故此處條件與舊版逐值等價。
	# C2: cr_down transition is part of the pure snapshot pose
	# (PureSimCore crouch_entry_frames); no deferred travel.

	# 副作用 2：著地診斷日誌（Debug 預設關閉，只在開啟時輸出）。
	_log_landing_diagnostics(target_state)

	return target_state

## 著地相關診斷日誌。舊鏈把它們夾在 landing 判定分支裡，其中
## 「landing 真的要播」與「被 spmove 擋下」兩條在實機上不可達
## （Player 的頭段先回傳了），統一後才第一次真的會輸出。
func _log_landing_diagnostics(target_state: String) -> void:
	if not FighterState.is_landing_active(movement_node):
		return
	var seat = movement_node.seat if "seat" in movement_node else "?"
	var lock_frames: int = int(movement_node.landing_lock_frames) if "landing_lock_frames" in movement_node else 0
	if target_state == "landing":
		var move_set_for_landing = movement_node.get_node_or_null("MoveSet")
		var active_move = move_set_for_landing.get_active_move_name() if move_set_for_landing and move_set_for_landing.has_method("get_active_move_name") else "none"
		Debug.log("[LANDING_ANIMATION_PLAY] %s | move=%s | lock_frames=%d" % [
			seat, active_move, lock_frames
		])
	elif lock_frames <= 0:
		# is_landing 為真卻沒有剩餘鎖幀 = 著地被中斷（Stage 1 不變式的破口，
		# test_25 的 check_invariants 也會抓）。
		Debug.log("[LANDING_INTERRUPTED] %s: is_landing=true but lock_frames=%d (should be false)" % [
			seat, lock_frames
		])

func update_animation_state(_dir_x: float, _crouch_input: bool) -> void:
	# C2: display follows the pure snapshot pose applied by
	# LiveShadowCompare; there is no tree travel to queue.
	# Callers stay for now (C3 deletes the shell); this no-op
	# guarantees no path can resurrect tree drive.
	pass
