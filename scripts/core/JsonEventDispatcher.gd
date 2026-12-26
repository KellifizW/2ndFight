class_name JsonEventDispatcher extends RefCounted
## Stage 3 priority 3a: JSON method-event scheduling, shadow mode.
##
## Computes which method-track events (cancel window open/close, fireball
## spawn, throw release) the character JSON says should fire as animation
## playback crosses their 60 FPS logical frames. In this slice the player
## only records the shadow schedule and compares it with the live
## AnimationPlayer method tracks; nothing here drives gameplay yet.
## The switch slice will dispatch these events for real and delete the
## method tracks, once parity is proven by frame tests.

var _json: CharacterJsonData = null
var _anim: String = ""
var _last_frame: float = -1.0


func _init(json_data: CharacterJsonData) -> void:
	_json = json_data


## Poll with the currently playing animation and its position in 60 FPS
## logical frames. Returns events crossed since the previous poll, each
## as {anim, logic_frame, method, args}. Animation changes reset the
## cursor so events at or before the first observed frame still fire.
func poll(anim_name: String, logic_frame: float) -> Array[Dictionary]:
	var fired: Array[Dictionary] = []
	if _json == null or anim_name == "":
		_anim = anim_name
		_last_frame = logic_frame
		return fired
	if anim_name != _anim or logic_frame < _last_frame:
		# New animation (or loop wrap): start from before frame 0 so
		# early events are not skipped.
		_last_frame = -1.0
	_anim = anim_name
	var anim: Dictionary = _json.get_animation(anim_name)
	var events: Array = anim.get("events", []) as Array
	for ev_var: Variant in events:
		var ev: Dictionary = ev_var as Dictionary
		if not bool(ev.get("enabled", true)):
			continue
		var frame: int = int(ev.get("logic_frame", -1))
		if float(frame) > _last_frame and float(frame) <= logic_frame:
			fired.append({
				"anim": anim_name,
				"logic_frame": frame,
				"method": str(ev.get("method", "")),
				"args": ev.get("args", []),
			})
	_last_frame = logic_frame
	return fired


func reset() -> void:
	_anim = ""
	_last_frame = -1.0
