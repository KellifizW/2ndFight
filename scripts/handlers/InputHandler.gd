class_name InputHandler extends RefCounted

# Handles all input-related operations for the movement system.
# Leftover Movement.get_input() path: still produces the same InputFrame
# mapping as keyboard / touch / tests, using the combat action names.
var movement_node: Object

func _init(movement: Object) -> void:
	movement_node = movement

func get_input() -> Dictionary:
	var seat: String = "player_a"
	if movement_node and "seat" in movement_node:
		seat = str(movement_node.seat)
	var sample: Dictionary = InputSampler.sample_device(seat)
	var input_dir: int = 0
	if InputSampler.held_flag(sample, "move_right"):
		input_dir += 1
	if InputSampler.held_flag(sample, "move_left"):
		input_dir -= 1
	var crouch_pressed: bool = InputSampler.held_flag(sample, "crouch")
	var jump_pressed: bool = InputSampler.just_flag(sample, "jump")
	var frame := InputFrame.from_dict({
		"input_dir": input_dir,
		"crouch_pressed": crouch_pressed,
		"jump_pressed": jump_pressed,
		"attack_type": "none",
	})
	return frame.to_dict()
