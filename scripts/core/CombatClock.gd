class_name CombatClock extends RefCounted
## JSON logic-frame combat clock.
##
## Advances independently of the AnimationTree playhead. Clip identity may
## still come from the display shell (tree node or landing clip name), but
## the frame used by events, boxes, sprites, and VFX is this clock.

const LOGIC_FPS: float = 60.0
const GODOT_DEFAULT_LENGTH_SECONDS: float = 1.0

var clip: String = ""
var logic_frame: float = 0.0
var length_logic_frames: float = 0.0
var loop_mode: String = "none"
var pingpong_dir: float = 1.0


func start(clip_name: String, json_data: CharacterJsonData, length_clip: String = "") -> void:
	clip = clip_name
	logic_frame = 0.0
	pingpong_dir = 1.0
	var lookup: String = length_clip if length_clip != "" else clip_name
	length_logic_frames = _length_logic_frames(json_data, lookup)
	loop_mode = _loop_mode(json_data, lookup)


## Mirror an externally driven pose (C2 snapshot display drive):
## clip/frame come from the pure snapshot, but length and loop
## mode must still resolve from JSON or readers such as AI
## recovery timing see length 0 and collapse (test_58).
func sync_pose(clip_name: String, frame: float, json_data: CharacterJsonData) -> void:
	clip = clip_name
	logic_frame = frame
	length_logic_frames = _length_logic_frames(json_data, clip_name) \
		if clip_name != "" else 0.0
	loop_mode = _loop_mode(json_data, clip_name) if clip_name != "" else "none"


func advance(delta_logic_frames: float) -> void:
	if delta_logic_frames == 0.0:
		return
	logic_frame += delta_logic_frames * pingpong_dir
	_apply_loop()


func logic_frame_index() -> int:
	return int(floor(logic_frame))


func pose() -> Dictionary:
	if clip == "":
		return {}
	return {
		"anim": clip,
		"frame": logic_frame_index(),
		"logic_frame": logic_frame,
	}


func _apply_loop() -> void:
	if length_logic_frames <= 0.0:
		if logic_frame < 0.0:
			logic_frame = 0.0
		return
	if loop_mode == "linear":
		while logic_frame >= length_logic_frames:
			logic_frame -= length_logic_frames
		while logic_frame < 0.0:
			logic_frame += length_logic_frames
		return
	if loop_mode == "pingpong":
		if pingpong_dir > 0.0 and logic_frame >= length_logic_frames:
			logic_frame = length_logic_frames - (logic_frame - length_logic_frames)
			pingpong_dir = -1.0
		elif pingpong_dir < 0.0 and logic_frame <= 0.0:
			logic_frame = -logic_frame
			pingpong_dir = 1.0
		logic_frame = clampf(logic_frame, 0.0, length_logic_frames)
		return
	if logic_frame > length_logic_frames:
		logic_frame = length_logic_frames
	if logic_frame < 0.0:
		logic_frame = 0.0


static func _length_logic_frames(json_data: CharacterJsonData, clip_name: String) -> float:
	if json_data == null or clip_name == "":
		return GODOT_DEFAULT_LENGTH_SECONDS * LOGIC_FPS
	var anim: Dictionary = json_data.get_animation(clip_name)
	if anim.is_empty():
		return GODOT_DEFAULT_LENGTH_SECONDS * LOGIC_FPS
	var frames: int = json_data.get_animation_length_logic_frames(clip_name)
	if frames > 0:
		return float(frames)
	var seconds: float = float(anim.get("length_seconds", 0.0))
	if seconds > 0.0:
		return seconds * LOGIC_FPS
	# Scene omitted length; Godot defaults Animation.length to 1.0s.
	return GODOT_DEFAULT_LENGTH_SECONDS * LOGIC_FPS


static func _loop_mode(json_data: CharacterJsonData, clip_name: String) -> String:
	if json_data == null or clip_name == "":
		return "none"
	var anim: Dictionary = json_data.get_animation(clip_name)
	if anim.is_empty():
		return "none"
	return str(anim.get("loop_mode", "none"))
