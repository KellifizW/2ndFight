class_name JumpHandler extends RefCounted

# Handles jump mechanics
var movement_node: Object

func _init(movement: Object) -> void:
	movement_node = movement

func handle_jump(jump_pressed: bool, input_dir: int, scale_factor: float, floor_y: int, is_special_moving: bool) -> void:
	if not MovementSim.try_start_jump(movement_node, jump_pressed, input_dir, scale_factor, floor_y, is_special_moving):
		return
	# Jump smoke stays in the shell: it instantiates a world-space VFX node.
	movement_node.spawn_vjump_smoke()
	Debug.log("[JUMP DEBUG] Jump started | jump_delay_duration: %.3fs -> jump_delay_timer: %d frames @120 FPS" % [movement_node.jump_delay_duration, movement_node.jump_delay_timer])
