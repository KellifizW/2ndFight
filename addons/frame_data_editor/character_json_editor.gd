class_name CharacterJsonEditor
extends RefCounted
## Reads one data/json character file and edits sprite_tracks values with
## targeted text replacement, so saving changes only the edited numbers
## and never reformats the rest of the file (minimal git diff).
##
## Model notes (schema v1):
## - animations.<anim>.sprite_timeline: display frames (logic_frame, region, texture)
## - animations.<anim>.sprite_tracks.animated_sprite.<prop>: key list
##   [{frame, time, value}], effective value = last key with frame <= logic frame,
##   falling back to defaults.animated_sprite.<prop>.
## Editing a frame upserts a key at that frame's logic_frame.

var path: String = ""
var text: String = ""
var data: Dictionary = {}
var dirty: bool = false


func load_file(p_path: String) -> Error:
	path = p_path
	if not FileAccess.file_exists(path):
		return ERR_FILE_NOT_FOUND
	text = FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return ERR_PARSE_ERROR
	data = parsed
	dirty = false
	return OK


func animation_names() -> Array:
	var names: Array = (data.get("animations", {}) as Dictionary).keys()
	names.sort()
	return names


func get_animation(anim_name: String) -> Dictionary:
	return (data.get("animations", {}) as Dictionary).get(anim_name, {})


## Display frames for the frame list: [{logic_frame, frame_index, region, texture}]
func display_frames(anim_name: String) -> Array:
	var anim := get_animation(anim_name)
	var timeline: Array = anim.get("sprite_timeline", [])
	if not timeline.is_empty():
		return timeline
	# Fallback: derive from the frame track keys.
	var frames: Array = []
	var tracks: Dictionary = anim.get("sprite_tracks", {}).get("animated_sprite", {})
	for key_var: Variant in tracks.get("frame", []):
		var key: Dictionary = key_var
		frames.append({
			"logic_frame": int(key.get("frame", 0)),
			"frame_index": int(key.get("value", 0)),
			"region": {},
			"texture": "",
		})
	return frames


func total_logic_frames(anim_name: String) -> int:
	var anim := get_animation(anim_name)
	if anim.has("length_logic_frames"):
		return int(anim["length_logic_frames"])
	var summary: Dictionary = anim.get("frame_summary", {})
	return int(summary.get("total_frames", 0))


## Effective animated_sprite props at a logic frame, defaults applied.
func effective_props(anim_name: String, logic_frame: int) -> Dictionary:
	var defaults: Dictionary = data.get("defaults", {}).get("animated_sprite", {})
	var result := {
		"scale": _vec2(defaults.get("scale", [0.51, 0.51])),
		"offset": _vec2(defaults.get("offset", [0, -50])),
		"rotation": float(defaults.get("rotation", 0.0)),
		"flip_h": bool(defaults.get("flip_h", false)),
		"body_offset": _vec2(defaults.get("body_offset", [0, 0])),
	}
	var tracks: Dictionary = get_animation(anim_name).get("sprite_tracks", {}).get("animated_sprite", {})
	for prop: String in result.keys():
		var chosen: Variant = null
		var found := false
		for key_var: Variant in tracks.get(prop, []):
			var key: Dictionary = key_var
			if int(key.get("frame", 0)) <= logic_frame:
				chosen = key.get("value")
				found = true
			else:
				break
		if found:
			if prop == "scale" or prop == "offset" or prop == "body_offset":
				result[prop] = _vec2(chosen)
			elif prop == "rotation":
				result[prop] = float(chosen)
			elif prop == "flip_h":
				result[prop] = bool(chosen)
	return result


## Boxes active at a logic frame: [{name, position: Vector2, size: Vector2}]
func boxes_at(anim_name: String, logic_frame: int) -> Array:
	var result: Array = []
	var boxes: Dictionary = get_animation(anim_name).get("boxes", {})
	for box_name: String in boxes:
		var chosen: Dictionary = {}
		for entry_var: Variant in (boxes[box_name] as Dictionary).get("timeline", []):
			var entry: Dictionary = entry_var
			if int(entry.get("logic_frame", 0)) <= logic_frame:
				chosen = entry
			else:
				break
		if chosen.is_empty() or bool(chosen.get("disabled", false)):
			continue
		if chosen.get("size") == null or chosen.get("position") == null:
			continue
		result.append({
			"name": box_name,
			"position": _vec2(chosen["position"]),
			"size": _vec2(chosen["size"]),
		})
	return result


## Upsert one prop key at logic_frame in the file text. Value is Vector2
## (scale/offset/body_offset), float (rotation) or bool (flip_h).
## body_offset is whole-character display displacement in game px,
## applied to the sprite node position on top of the physics body.
func set_prop(anim_name: String, prop: String, logic_frame: int, value: Variant) -> Error:
	var new_text := _upsert_key_text(text, anim_name, prop, logic_frame, value)
	if new_text.is_empty():
		return ERR_INVALID_DATA
	if new_text != text:
		text = new_text
		var parsed: Variant = JSON.parse_string(text)
		if typeof(parsed) != TYPE_DICTIONARY:
			return ERR_PARSE_ERROR
		data = parsed
		dirty = true
	return OK


## --- Special move data (moves.specials.<name>.data) -------------------
## JSON is the single source of truth for specials (slice 2 deleted the
## .tres files); the plugin edits these fields directly in the JSON.

func special_names() -> Array:
	var names: Array = (data.get("moves", {}) as Dictionary).get("specials", {}).keys()
	names.sort()
	return names


func get_special(special_name: String) -> Dictionary:
	var entry: Dictionary = (data.get("moves", {}) as Dictionary).get("specials", {}).get(special_name, {})
	return entry.get("data", {})


## Targeted text replacement of one scalar field inside
## moves.specials.<special>.data; every other byte stays untouched.
func set_special_field(special_name: String, field: String, value: Variant) -> Error:
	var moves_idx := _find_key(text, "moves", 0)
	if moves_idx == -1:
		return ERR_INVALID_DATA
	var specials_idx := _find_key(text, "specials", moves_idx)
	if specials_idx == -1:
		return ERR_INVALID_DATA
	var special_idx := _find_key(text, special_name, specials_idx)
	if special_idx == -1:
		return ERR_INVALID_DATA
	var data_idx := _find_key(text, "data", special_idx)
	if data_idx == -1:
		return ERR_INVALID_DATA
	var obj_open := text.find("{", data_idx)
	if obj_open == -1:
		return ERR_INVALID_DATA
	var obj_close := _match_bracket(text, obj_open)
	if obj_close == -1:
		return ERR_INVALID_DATA
	var field_idx := _find_key(text, field, obj_open)
	if field_idx == -1 or field_idx > obj_close:
		return ERR_INVALID_DATA
	var v_start := field_idx
	while v_start < text.length() and text[v_start] in " \t\n":
		v_start += 1
	if text[v_start] in "[{\"":
		return ERR_INVALID_DATA  # only scalar fields are editable here
	var v_end := v_start
	while v_end < text.length() and text[v_end] not in ",\n}":
		v_end += 1
	var formatted: String
	if value is bool:
		formatted = "true" if value else "false"
	elif value is int:
		formatted = str(value)
	else:
		formatted = _format_number(float(value))
	var new_text := text.left(v_start) + formatted + text.substr(v_end)
	if new_text != text:
		var parsed: Variant = JSON.parse_string(new_text)
		if typeof(parsed) != TYPE_DICTIONARY:
			return ERR_PARSE_ERROR
		text = new_text
		data = parsed
		dirty = true
	return OK


func save() -> Error:
	# Backup the previous on-disk version under user:// before overwriting.
	var backup_dir := "user://frame_data_editor_backups"
	DirAccess.make_dir_recursive_absolute(backup_dir)
	if FileAccess.file_exists(path):
		var stamp := Time.get_datetime_string_from_system().replace(":", "-")
		var backup_path := "%s/%s.%s.bak" % [backup_dir, path.get_file(), stamp]
		var old := FileAccess.get_file_as_string(path)
		var bf := FileAccess.open(backup_path, FileAccess.WRITE)
		if bf:
			bf.store_string(old)
			bf.close()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(text)
	f.close()
	dirty = false
	return OK


func revert() -> Error:
	return load_file(path)


static func _vec2(v: Variant) -> Vector2:
	if v is Array and (v as Array).size() >= 2:
		return Vector2(float(v[0]), float(v[1]))
	return Vector2.ZERO


# --- Targeted text editing -------------------------------------------------
# The JSON files are pretty-printed with 2-space indent and sorted keys.
# We locate animations.<anim>.sprite_tracks.animated_sprite.<prop> in the
# raw text and replace/insert a single key object, leaving every other
# byte untouched.

static func _format_number(v: float) -> String:
	if is_equal_approx(v, roundf(v)) and absf(v) < 100000000.0:
		return str(int(roundf(v)))
	var s := "%.6f" % v
	while s.ends_with("0"):
		s = s.left(s.length() - 1)
	if s.ends_with("."):
		s += "0"
	return s


static func _format_value(value: Variant, indent: String) -> String:
	if value is Vector2:
		var v: Vector2 = value
		return "[\n%s  %s,\n%s  %s\n%s]" % [
			indent, _format_number(v.x), indent, _format_number(v.y), indent]
	if value is bool:
		return "true" if value else "false"
	return _format_number(float(value))


static func _key_object_text(logic_frame: int, value: Variant, indent: String) -> String:
	# indent = indentation of the "{" line; fields sit one level deeper.
	var field := indent + "  "
	return "{\n%s\"frame\": %d,\n%s\"time\": %s,\n%s\"value\": %s\n%s}" % [
		field, logic_frame,
		field, _format_number(float(logic_frame) / 60.0),
		field, _format_value(value, field),
		indent]


## Find the index just past `"key":` searching from `from`, or -1.
static func _find_key(src: String, key: String, from: int) -> int:
	var needle := "\"%s\":" % key
	var idx := src.find(needle, from)
	if idx == -1:
		return -1
	return idx + needle.length()


## Given index of an opening brace/bracket, return index just past its match.
static func _match_bracket(src: String, open_idx: int) -> int:
	var open_ch := src[open_idx]
	var close_ch := "}" if open_ch == "{" else "]"
	var depth := 0
	var i := open_idx
	var in_string := false
	while i < src.length():
		var ch := src[i]
		if in_string:
			if ch == "\\":
				i += 1
			elif ch == "\"":
				in_string = false
		elif ch == "\"":
			in_string = true
		elif ch == open_ch:
			depth += 1
		elif ch == close_ch:
			depth -= 1
			if depth == 0:
				return i + 1
		i += 1
	return -1


static func _line_indent(src: String, idx: int) -> String:
	var line_start := src.rfind("\n", idx - 1) + 1
	var indent := ""
	var i := line_start
	while i < src.length() and (src[i] == " " or src[i] == "\t"):
		indent += src[i]
		i += 1
	return indent


static func _upsert_key_text(src: String, anim_name: String, prop: String, logic_frame: int, value: Variant) -> String:
	var anims_idx := _find_key(src, "animations", 0)
	if anims_idx == -1:
		return ""
	var anim_idx := _find_key(src, anim_name, anims_idx)
	if anim_idx == -1:
		return ""
	var tracks_idx := _find_key(src, "sprite_tracks", anim_idx)
	if tracks_idx == -1:
		return ""
	var sprite_idx := _find_key(src, "animated_sprite", tracks_idx)
	if sprite_idx == -1:
		return ""
	# animated_sprite value: object (possibly {}).
	var obj_open := src.find("{", sprite_idx)
	if obj_open == -1:
		return ""
	var obj_close := _match_bracket(src, obj_open)
	if obj_close == -1:
		return ""
	var obj_indent := _line_indent(src, src.rfind("\"animated_sprite\"", sprite_idx))
	var prop_indent := obj_indent + "  "

	var prop_idx := _find_key(src, prop, obj_open)
	if prop_idx == -1 or prop_idx > obj_close:
		# Insert a whole new prop array into animated_sprite.
		var key_text := _key_object_text(logic_frame, value, prop_indent + "    ")
		var prop_text := "\"%s\": [\n%s%s\n%s]" % [prop, prop_indent + "    ", key_text, prop_indent]
		if src.substr(obj_open, obj_close - obj_open).strip_edges() == "{}":
			return src.left(obj_open) + "{\n" + prop_indent + prop_text + "\n" + obj_indent + "}" + src.substr(obj_close)
		# Insert as first prop (key order in file is alphabetical; a new
		# prop out of order is still valid and keeps the diff tiny).
		var insert_at := src.find("\n", obj_open) + 1
		return src.left(insert_at) + prop_indent + prop_text + ",\n" + src.substr(insert_at)

	# Existing prop array: scan its key objects.
	var arr_open := src.find("[", prop_idx)
	if arr_open == -1 or arr_open > obj_close:
		return ""
	var arr_close := _match_bracket(src, arr_open)
	if arr_close == -1:
		return ""
	var keys: Array = []  # [{frame, start, end, indent}]
	var i := arr_open + 1
	while i < arr_close - 1:
		var brace := src.find("{", i)
		if brace == -1 or brace >= arr_close - 1:
			break
		var brace_end := _match_bracket(src, brace)
		if brace_end == -1:
			return ""
		var frame_idx := _find_key(src, "frame", brace)
		var frame_val := -1
		if frame_idx != -1 and frame_idx < brace_end:
			frame_val = int(src.substr(frame_idx, brace_end - frame_idx).strip_edges().split(",")[0].split("\n")[0])
		keys.append({
			"frame": frame_val,
			"start": brace,
			"end": brace_end,
			"indent": _line_indent(src, brace),
		})
		i = brace_end

	var key_indent: String = keys[0]["indent"] if not keys.is_empty() else prop_indent + "  "
	for k: Dictionary in keys:
		if int(k["frame"]) == logic_frame:
			# Replace just the value inside this key object.
			var value_idx := _find_key(src, "value", int(k["start"]))
			if value_idx == -1 or value_idx > int(k["end"]):
				return ""
			var v_start := value_idx
			while v_start < src.length() and src[v_start] in " \t\n":
				v_start += 1
			var v_end: int
			if src[v_start] == "[" or src[v_start] == "{":
				v_end = _match_bracket(src, v_start)
			else:
				v_end = v_start
				while v_end < src.length() and src[v_end] not in ",\n}":
					v_end += 1
			var field_indent := _line_indent(src, src.rfind("\"value\"", value_idx))
			return src.left(v_start) + _format_value(value, field_indent) + src.substr(v_end)

	# Insert a new key object in frame order.
	var new_key := _key_object_text(logic_frame, value, key_indent)
	if keys.is_empty():
		return src.left(arr_open + 1) + "\n" + key_indent + new_key + "\n" + prop_indent + src.substr(arr_close - 1)
	for k: Dictionary in keys:
		if int(k["frame"]) > logic_frame:
			var at := int(k["start"]) - key_indent.length()
			return src.left(at) + key_indent + new_key + ",\n" + src.substr(at)
	var last: Dictionary = keys[keys.size() - 1]
	return src.left(int(last["end"])) + ",\n" + key_indent + new_key + src.substr(int(last["end"]))
