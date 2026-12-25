extends "res://tests/frame_tests/frame_test_case.gd"
## Stage 3 priority 1: CharacterJsonData read-only runtime parity.
##
## The extracted character JSON (data/json/*.json) is not yet driving
## gameplay; live .tscn/.tres scenes remain authoritative.  This case is the
## safety net for the later runtime switch: it loads every character through
## CharacterJsonData inside Godot, checks integer-frame queries
## (frame_summary / active_windows / get_box_at_frame / events / sounds)
## against known values, and cross-checks the spawned DAV/DEN fighters'
## live AnimationPlayer length and audio stream paths against the JSON.
## Zero gameplay behaviour change: nothing here mutates the world.

const EXPECTED: Dictionary = {
	"DAV": {
		"animations": 49, "sounds": 23,
		"st_hp_total": 30, "st_hp_startup": 9, "st_hp_active": 4,
		"st_hp_first": 9, "st_hp_last": 13,
		"st_hp_pos": Vector2(70, -70), "st_hp_size": Vector2(130, 60),
	},
	"DEN": {
		"animations": 44, "sounds": 22,
		"st_hp_total": 31, "st_hp_startup": 10, "st_hp_active": 5,
		"st_hp_first": 10, "st_hp_last": 15,
		"st_hp_pos": Vector2(80, -70), "st_hp_size": Vector2(160, 50),
	},
	"WOO": {
		"animations": 44, "sounds": 13,
		"st_hp_total": 38, "st_hp_startup": 10, "st_hp_active": 4,
		"st_hp_first": 10, "st_hp_last": 14,
		"st_hp_pos": Vector2(75, -50), "st_hp_size": Vector2(130, 60),
	},
}


func run() -> bool:
	await await_frames(10)

	var loaded: Dictionary = {}
	for char_id in EXPECTED.keys():
		var data: CharacterJsonData = CharacterJsonData.load_for_character(char_id)
		check(data != null, "%s CharacterJsonData 應可載入" % char_id)
		if data == null:
			continue
		loaded[char_id] = data
		_check_character_json(char_id, data)

	_check_events_and_specials(loaded)
	_check_live_fighter(p1, loaded.get("DAV"), "DAV")
	_check_live_fighter(p2, loaded.get("DEN"), "DEN")

	return not has_failures()


func _check_character_json(char_id: String, data: CharacterJsonData) -> void:
	var exp: Dictionary = EXPECTED[char_id]
	check(data.character_id == char_id,
		"%s JSON character_id 應為 %s，實為 %s" % [char_id, char_id, data.character_id])
	check(data.get_animation_names().size() == int(exp["animations"]),
		"%s JSON 動畫數應為 %d，實為 %d" % [char_id, int(exp["animations"]), data.get_animation_names().size()])
	var sounds: Dictionary = data.data.get("sounds", {}) as Dictionary
	check(sounds.size() == int(exp["sounds"]),
		"%s JSON 音效數應為 %d，實為 %d" % [char_id, int(exp["sounds"]), sounds.size()])
	for sound_name in sounds.keys():
		var stream_path: String = data.get_sound_stream_path(str(sound_name))
		check(stream_path != "" and FileAccess.file_exists(stream_path),
			"%s 音效 %s 的 stream 路徑應存在，實為 %s" % [char_id, str(sound_name), stream_path])

	var summary: Dictionary = data.get_frame_summary("st_hp")
	check(not summary.is_empty(), "%s st_hp frame_summary 不應為空" % char_id)
	check(int(summary.get("total_frames", -1)) == int(exp["st_hp_total"]),
		"%s st_hp total_frames 應為 %d，實為 %s" % [char_id, int(exp["st_hp_total"]), str(summary.get("total_frames"))])
	check(int(summary.get("startup_frames", -1)) == int(exp["st_hp_startup"]),
		"%s st_hp startup_frames 應為 %d，實為 %s" % [char_id, int(exp["st_hp_startup"]), str(summary.get("startup_frames"))])
	check(int(summary.get("active_frames", -1)) == int(exp["st_hp_active"]),
		"%s st_hp active_frames 應為 %d，實為 %s" % [char_id, int(exp["st_hp_active"]), str(summary.get("active_frames"))])
	check(data.get_animation_length_logic_frames("st_hp") == int(exp["st_hp_total"]),
		"%s st_hp length_logic_frames 應與 total_frames 一致" % char_id)

	var windows: Array = data.get_active_windows("st_hp", "hitbox")
	check(windows.size() == 1, "%s st_hp hitbox 應只有 1 個 active window，實為 %d" % [char_id, windows.size()])
	if windows.size() == 1:
		var win: Dictionary = windows[0] as Dictionary
		check(int(win.get("start_frame", -1)) == int(exp["st_hp_first"]),
			"%s st_hp hitbox start_frame 應為 %d，實為 %s" % [char_id, int(exp["st_hp_first"]), str(win.get("start_frame"))])
		check(int(win.get("end_frame", -1)) == int(exp["st_hp_last"]),
			"%s st_hp hitbox end_frame 應為 %d，實為 %s" % [char_id, int(exp["st_hp_last"]), str(win.get("end_frame"))])

	var first: int = int(exp["st_hp_first"])
	var last: int = int(exp["st_hp_last"])
	var before: Dictionary = data.get_box_at_frame("st_hp", "hitbox", first - 1)
	check(not bool(before.get("active", true)),
		"%s st_hp hitbox 在第 %d 幀（startup）不應 active" % [char_id, first - 1])
	var during: Dictionary = data.get_box_at_frame("st_hp", "hitbox", first)
	check(bool(during.get("active", false)),
		"%s st_hp hitbox 在第 %d 幀應 active" % [char_id, first])
	check((during.get("position", Vector2.ZERO) as Vector2) == (exp["st_hp_pos"] as Vector2),
		"%s st_hp hitbox position 應為 %s，實為 %s" % [char_id, str(exp["st_hp_pos"]), str(during.get("position"))])
	check((during.get("size", Vector2.ZERO) as Vector2) == (exp["st_hp_size"] as Vector2),
		"%s st_hp hitbox size 應為 %s，實為 %s" % [char_id, str(exp["st_hp_size"]), str(during.get("size"))])
	var after: Dictionary = data.get_box_at_frame("st_hp", "hitbox", last)
	check(not bool(after.get("active", true)),
		"%s st_hp hitbox 在第 %d 幀（window 結束，end exclusive）不應 active" % [char_id, last])

	var sprite0: Dictionary = data.get_sprite_frame_at_frame("st_hp", 0)
	check(str(sprite0.get("sprite_anim", "")) == "st_hp",
		"%s st_hp 第 0 幀 sprite_anim 應為 st_hp，實為 %s" % [char_id, str(sprite0.get("sprite_anim"))])
	check(FileAccess.file_exists(str(sprite0.get("texture", ""))),
		"%s st_hp 第 0 幀 texture 路徑應存在，實為 %s" % [char_id, str(sprite0.get("texture"))])

	var normals: Dictionary = data.get_normal_moves()
	check(abs(float(normals.get("st_hp_damage", -1.0)) - 9.0) < 0.001,
		"%s st_hp_damage 應為 9.0，實為 %s" % [char_id, str(normals.get("st_hp_damage"))])


func _check_events_and_specials(loaded: Dictionary) -> void:
	var dav: CharacterJsonData = loaded.get("DAV")
	if dav != null:
		var open_events: Array[Dictionary] = dav.get_events_at_frame("st_lp", 3)
		check(open_events.size() == 1 and str(open_events[0].get("method", "")) == "_open_cancel_window",
			"DAV st_lp 第 3 幀應有 _open_cancel_window 事件，實為 %s" % str(open_events))
		var close_events: Array[Dictionary] = dav.get_events_at_frame("st_lp", 6)
		check(close_events.size() == 1 and str(close_events[0].get("method", "")) == "_close_cancel_window",
			"DAV st_lp 第 6 幀應有 _close_cancel_window 事件，實為 %s" % str(close_events))
		# Embedded live value (priority-2 reconciliation must preserve it):
		# DAV.tscn smd_fireballL damage=6.0, fallback .tres says 8.0.
		var fireball_l: Dictionary = dav.get_special_move("smd_fireballL")
		check(abs(float(fireball_l.get("damage", -1.0)) - 6.0) < 0.001,
			"DAV smd_fireballL JSON damage 應保留內嵌 live 值 6.0，實為 %s" % str(fireball_l.get("damage")))

	var den: CharacterJsonData = loaded.get("DEN")
	if den != null:
		var spawn_events: Array[Dictionary] = den.get_events_at_frame("fireball", 16)
		check(spawn_events.size() == 1 and str(spawn_events[0].get("method", "")) == "_spawn_fireball",
			"DEN fireball 第 16 幀應有 _spawn_fireball 事件，實為 %s" % str(spawn_events))
		var fireball: Dictionary = den.get_special_move("smd_fireball")
		check(abs(float(fireball.get("damage", -1.0)) - 8.0) < 0.001,
			"DEN smd_fireball JSON damage 應為 8.0，實為 %s" % str(fireball.get("damage")))
		check(int(fireball.get("hitstun_frames", -1)) == 18,
			"DEN smd_fireball JSON hitstun_frames 應為 18，實為 %s" % str(fireball.get("hitstun_frames")))


func _check_live_fighter(fighter: Node, data: CharacterJsonData, char_id: String) -> void:
	check(fighter != null, "%s live fighter 不應為 null" % char_id)
	check(data != null, "%s JSON data 不應為 null" % char_id)
	if fighter == null or data == null:
		return
	var anim_player: AnimationPlayer = fighter.get_node_or_null("AnimationPlayer") as AnimationPlayer
	check(anim_player != null, "%s live fighter 應有 AnimationPlayer" % char_id)
	if anim_player != null:
		check(anim_player.has_animation("st_hp"), "%s live AnimationPlayer 應有 st_hp" % char_id)
		if anim_player.has_animation("st_hp"):
			var live_frames: int = int(round(anim_player.get_animation("st_hp").length * 60.0))
			check(live_frames == data.get_animation_length_logic_frames("st_hp"),
				"%s st_hp live 動畫長度 %d 幀應與 JSON %d 幀一致" % [
					char_id, live_frames, data.get_animation_length_logic_frames("st_hp")])
	var grunt: AudioStreamPlayer = fighter.get_node_or_null("AttackGrunt_h1") as AudioStreamPlayer
	check(grunt != null and grunt.stream != null, "%s live AttackGrunt_h1 應有 stream" % char_id)
	if grunt != null and grunt.stream != null:
		check(grunt.stream.resource_path == data.get_sound_stream_path("AttackGrunt_h1"),
			"%s AttackGrunt_h1 live stream %s 應與 JSON %s 一致" % [
				char_id, grunt.stream.resource_path, data.get_sound_stream_path("AttackGrunt_h1")])
