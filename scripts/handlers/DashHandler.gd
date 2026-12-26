class_name DashHandler extends RefCounted

@export var debug_dash: bool = false

# Handles dash and backdash logic
var movement_node: Object

func _init(movement: Object) -> void:
	movement_node = movement

func handle_dash(input_dir: int, scale_factor: float, is_special_moving: bool) -> void:
	var seat = movement_node.seat if "seat" in movement_node else "?"
	if debug_dash and Engine.get_physics_frames() % 30 == 0 and input_dir != 0:  # 每 30 幀輸出一次（0.25秒）
		Debug.log("[DASH DEBUG] %s | input_dir=%d | neutral_timer=%.1f | pending_dir=%d | last_input=%d | conditions: on_floor=%s, attacking=%s, dashing=%s" % [
			seat, input_dir, movement_node.neutral_timer, movement_node.pending_dash_dir,
			movement_node.last_input_dir, movement_node.is_on_floor(), FighterState.is_attacking_active(movement_node), FighterState.is_dashing_active(movement_node)
		])

	var started: String = MovementSim.handle_dash(movement_node, input_dir, scale_factor, is_special_moving)
	# Smoke and dash audio stay in the shell.
	if started == MovementSim.DASH_FORWARD:
		if debug_dash:
			Debug.log("[DASH STARTED] %s | timer_frames=%d | vel=%d | speed_value=%.0f" % [
				seat, movement_node.dash_timer, movement_node.fixed_velocity.x, movement_node.dash_initial_speed
			])
		movement_node.spawn_dash_smoke()
		movement_node.play_dash_sound(false)
	elif started == MovementSim.DASH_BACK:
		if debug_dash:
			Debug.log("[BACKDASH STARTED] %s | timer_frames=%d | vel=%d | speed_value=%.0f" % [
				seat, movement_node.dash_timer, movement_node.fixed_velocity.x, movement_node.dash_initial_speed
			])
		movement_node.spawn_bdash_smoke()
		movement_node.play_dash_sound(true)
