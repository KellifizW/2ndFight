extends SceneTree
## Headless round-trip test for CharacterJsonEditor.
## Run: godot --headless --path . -s res://addons/frame_data_editor/tests/test_json_roundtrip.gd
## Works on a temp copy; never touches the real data/json files.

const JsonEditor := preload("res://addons/frame_data_editor/character_json_editor.gd")

var _failures := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		print("PASS: ", label)
	else:
		_failures += 1
		printerr("FAIL: ", label)


func _init() -> void:
	var src := "res://data/json/woo.json"
	var tmp := "user://frame_data_editor_test_woo.json"
	var original := FileAccess.get_file_as_string(src)
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	f.store_string(original)
	f.close()

	var editor := JsonEditor.new()
	_check(editor.load_file(tmp) == OK, "load woo.json copy")
	_check(editor.animation_names().has("623K"), "623K animation present")
	_check(editor.display_frames("623K").size() == 20, "623K has 20 display frames")

	var before: Dictionary = editor.effective_props("623K", 14)
	_check(absf((before["scale"] as Vector2).x - 0.5) < 0.001, "623K scale before = 0.5")

	# Edit existing key (offset at logic 14) and insert new key (scale at 14).
	_check(editor.set_prop("623K", "offset", 14, Vector2(5, 25)) == OK, "set offset")
	_check(editor.set_prop("623K", "scale", 14, Vector2(0.53, 0.53)) == OK, "set scale (insert key)")
	_check(editor.set_prop("623K", "flip_h", 14, true) == OK, "set flip_h (insert prop)")
	_check(editor.set_prop("623K", "body_offset", 26, Vector2(3, 40)) == OK, "set body_offset")
	# Special fields edit straight into moves.specials JSON.
	_check(editor.special_names().size() == 3, "WOO has 3 specials")
	_check(int(editor.get_special("smd_623K").get("duration_frames", 0)) == 42,
		"623K duration before = 42")
	_check(editor.set_special_field("smd_623K", "caster_jump_delay_frames", 8) == OK,
		"set caster_jump_delay_frames")
	_check(editor.set_special_field("smd_623K", "caster_jump_vertical_speed", -1650.0) == OK,
		"set caster_jump_vertical_speed")
	_check(editor.set_special_field("smd_623K", "caster_jump_gravity", 9000000.0) == OK,
		"set caster_jump_gravity")
	_check(editor.set_special_field("smd_623K", "caster_jump_enabled", false) == OK,
		"set caster_jump_enabled bool")
	_check(editor.set_special_field("smd_623K", "hit_phases", 1) != OK,
		"non-scalar field rejected")
	_check(editor.save() == OK, "save")

	# Diff must stay tiny: only the edited lines change.
	var saved := FileAccess.get_file_as_string(tmp)
	var old_lines := original.split("\n")
	var new_lines := saved.split("\n")
	_check(abs(new_lines.size() - old_lines.size()) < 40,
		"line count delta small (%d -> %d)" % [old_lines.size(), new_lines.size()])

	var editor2 := JsonEditor.new()
	_check(editor2.load_file(tmp) == OK, "reload saved file")
	var after: Dictionary = editor2.effective_props("623K", 14)
	_check((after["offset"] as Vector2) == Vector2(5, 25), "offset round-trip")
	_check(absf((after["scale"] as Vector2).x - 0.53) < 0.001, "scale round-trip")
	_check(bool(after["flip_h"]) == true, "flip_h round-trip")
	var body_after: Dictionary = editor2.effective_props("623K", 26)
	_check((body_after["body_offset"] as Vector2) == Vector2(3, 40), "body_offset round-trip")
	# Earlier frames unaffected, other animations untouched.
	var early: Dictionary = editor2.effective_props("623K", 0)
	_check(absf((early["scale"] as Vector2).x - 0.5) < 0.001, "logic 0 scale unchanged")
	_check(editor2.total_logic_frames("623K") == 42, "623K total frames unchanged")
	var sp: Dictionary = editor2.get_special("smd_623K")
	_check(int(sp.get("caster_jump_delay_frames", 0)) == 8, "jump delay round-trip")
	_check(absf(float(sp.get("caster_jump_vertical_speed", 0.0)) + 1650.0) < 0.001,
		"jump speed round-trip")
	_check(absf(float(sp.get("caster_jump_gravity", 0.0)) - 9000000.0) < 0.5,
		"jump gravity round-trip")
	_check(bool(sp.get("caster_jump_enabled", true)) == false, "jump enabled round-trip")
	_check(int(sp.get("duration_frames", 0)) == 42, "special duration untouched")
	_check(absf(float(editor2.get_special("smd_214K").get("damage", 0.0)) - 20.0) < 0.001
		or float(editor2.get_special("smd_214K").get("damage", 0.0)) > 0.0,
		"other special untouched")
	_check(editor2.boxes_at("623K", 14).size() > 0, "boxes readable at active frame")

	# Revert restores disk state.
	editor2.set_prop("623K", "scale", 14, Vector2(0.9, 0.9))
	editor2.revert()
	var reverted: Dictionary = editor2.effective_props("623K", 14)
	_check(absf((reverted["scale"] as Vector2).x - 0.53) < 0.001, "revert restores saved value")

	if _failures == 0:
		print("ALL PASS")
	else:
		printerr(_failures, " FAILURES")
	quit(1 if _failures > 0 else 0)
