@tool
extends VBoxContainer
## Frame Data dock: pick character -> animation -> frame, tweak
## scale/offset/body_offset/rotation/flip with live preview, save to JSON.
## Edits upsert a sprite_tracks key at the frame's logic_frame.

const JsonEditor := preload("res://addons/frame_data_editor/character_json_editor.gd")
const PreviewScript := preload("res://addons/frame_data_editor/frame_preview.gd")
const CurvePreviewScript := preload("res://addons/frame_data_editor/special_curve_preview.gd")

# Special fields: [field, label, min, max, step, advanced]
# JSON moves.specials is the single source of truth (no .tres anymore).
const SPECIAL_FIELDS: Array = [
	["caster_jump_enabled", "Caster Jump", 0, 1, 1, false],
	["caster_jump_delay_frames", "Jump Delay (f)", 0, 60, 1, false],
	["caster_jump_vertical_speed", "Jump Speed Y", -4000, 0, 10, false],
	["caster_jump_gravity", "Jump Gravity", 0, 20000000, 100000, false],
	["duration_frames", "Duration (f)", 1, 300, 1, false],
	["movement_duration_frames", "Movement Dur (f)", 0, 300, 1, false],
	["move_distance", "Move Distance", 0, 1000, 1, false],
	["damage", "Damage", 0, 200, 1, false],
	["hitstun_frames", "Hitstun (f)", 0, 120, 1, false],
	["blockstun_frames", "Blockstun (f)", 0, 120, 1, false],
	["knockback", "Knockback", 0, 1000, 10, false],
	["acceleration_curve", "Accel Curve 0-3", 0, 3, 1, true],
	["stationary_ratio", "Stationary Ratio", 0, 1, 0.01, true],
	["acceleration_ratio", "Accel Ratio", 0, 1, 0.01, true],
	["deceleration_ratio", "Decel Ratio", 0, 1, 0.01, true],
	["gravity", "Gravity (fallback)", 0, 20000000, 100000, true],
	["trajectory_delay_frames", "Trajectory Delay (f)", 0, 60, 1, true],
	["is_projectile", "Is Projectile", 0, 1, 1, true],
	["projectile_speed", "Projectile Speed", 0, 3000, 10, true],
	["is_multi_hit", "Is Multi Hit", 0, 1, 1, true],
	["is_freeze", "Is Freeze", 0, 1, 1, true],
	["penetrable", "Penetrable", 0, 1, 1, true],
	["knockfly_force_enable", "Knockfly Force", 0, 1, 1, true],
	["knockfly_horizontal_speed", "Knockfly Speed X", 0, 6000, 50, true],
	["knockfly_vertical_speed", "Knockfly Speed Y", -4000, 0, 10, true],
	["knockfly_gravity", "Knockfly Gravity", 0, 20000000, 100000, true],
]
const SPECIAL_BOOL_FIELDS := ["caster_jump_enabled", "is_projectile",
	"is_multi_hit", "is_freeze", "penetrable", "knockfly_force_enable"]
const SPECIAL_INT_FIELDS := ["caster_jump_delay_frames", "duration_frames",
	"movement_duration_frames", "hitstun_frames", "blockstun_frames",
	"acceleration_curve", "trajectory_delay_frames"]

const CHARACTERS := {
	"DAV": "res://data/json/dav.json",
	"DEN": "res://data/json/den.json",
	"WOO": "res://data/json/woo.json",
	"FIREN": "res://data/json/firen.json",
}

var _editor: RefCounted
var _character_option: OptionButton
var _anim_option: OptionButton
var _frame_list: ItemList
var _preview: Control
var _status: Label
var _content: VBoxContainer
var _play_button: Button
var _spins: Dictionary = {}  # name -> SpinBox
var _flip_check: CheckBox
var _special_option: OptionButton
var _curve_preview: Control
var _special_fields_box: VBoxContainer
var _advanced_box: VBoxContainer
var _special_name: String = ""
var _ghost_check: CheckBox
var _boxes_check: CheckBox

var _anim_name: String = ""
var _frames: Array = []
var _frame_index: int = 0
var _playing: bool = false
var _play_accum: float = 0.0
var _updating_ui: bool = false
var _texture_cache: Dictionary = {}


func _ready() -> void:
	_build_ui()
	_load_character("WOO")


func _process(delta: float) -> void:
	if not _playing or _frames.size() < 2:
		return
	_play_accum += delta * 60.0
	var guard := 0
	while _play_accum >= _frame_duration(_frame_index) and guard < 10:
		_play_accum -= _frame_duration(_frame_index)
		_select_frame((_frame_index + 1) % _frames.size(), false)
		guard += 1


func _frame_duration(index: int) -> float:
	var total: int = _editor.total_logic_frames(_anim_name)
	var cur := int(_frames[index].get("logic_frame", 0))
	var nxt := total
	if index + 1 < _frames.size():
		nxt = int(_frames[index + 1].get("logic_frame", total))
	return maxf(1.0, float(nxt - cur))


# --- UI construction -------------------------------------------------------

func _build_ui() -> void:
	# Whole dock scrolls: controls below Rotation (flip/body offset/
	# save) were unreachable when dock height was limited (Wan).
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 6)
	scroll.add_child(_content)

	var title := Label.new()
	title.text = "Frame Data Editor"
	title.add_theme_font_size_override("font_size", 16)
	_content.add_child(title)

	_character_option = OptionButton.new()
	for name: String in CHARACTERS:
		_character_option.add_item(name)
	_character_option.selected = 2
	_character_option.item_selected.connect(func(i: int) -> void:
		_load_character(_character_option.get_item_text(i)))
	_content.add_child(_character_option)

	_anim_option = OptionButton.new()
	_anim_option.item_selected.connect(func(i: int) -> void:
		_load_animation(_anim_option.get_item_text(i)))
	_content.add_child(_anim_option)

	_preview = PreviewScript.new()
	_content.add_child(_preview)

	var toggles := HBoxContainer.new()
	_play_button = Button.new()
	_play_button.text = "▶ Play"
	_play_button.pressed.connect(_toggle_play)
	toggles.add_child(_play_button)
	_ghost_check = CheckBox.new()
	_ghost_check.text = "Idle ghost"
	_ghost_check.button_pressed = true
	_ghost_check.toggled.connect(func(on: bool) -> void:
		_preview.show_ghost = on
		_preview.refresh())
	toggles.add_child(_ghost_check)
	_boxes_check = CheckBox.new()
	_boxes_check.text = "Boxes"
	_boxes_check.button_pressed = true
	_boxes_check.toggled.connect(func(on: bool) -> void:
		_preview.show_boxes = on
		_preview.refresh())
	toggles.add_child(_boxes_check)
	_content.add_child(toggles)

	_frame_list = ItemList.new()
	_frame_list.custom_minimum_size = Vector2(0, 150)
	_frame_list.set_fixed_icon_size(Vector2i(40, 40))
	_frame_list.item_selected.connect(func(i: int) -> void: _select_frame(i, true))
	_content.add_child(_frame_list)

	_add_spin_row("Scale X", "scale_x", 0.05, 3.0, 0.005)
	_add_spin_row("Scale Y", "scale_y", 0.05, 3.0, 0.005)
	_add_spin_row("Offset X", "offset_x", -400.0, 400.0, 1.0)
	_add_spin_row("Offset Y", "offset_y", -400.0, 400.0, 1.0)
	_add_spin_row("Body Offset X", "body_offset_x", -400.0, 400.0, 1.0)
	_add_spin_row("Body Offset Y", "body_offset_y", -400.0, 400.0, 1.0)
	_add_spin_row("Rotation°", "rotation_deg", -180.0, 180.0, 0.5)

	_flip_check = CheckBox.new()
	_flip_check.text = "Flip H"
	_flip_check.toggled.connect(func(on: bool) -> void: _apply_edit("flip_h", on))
	_content.add_child(_flip_check)

	_content.add_child(HSeparator.new())
	var special_title := Label.new()
	special_title.text = "Special Move (JSON moves.specials)"
	special_title.add_theme_font_size_override("font_size", 14)
	_content.add_child(special_title)
	_special_option = OptionButton.new()
	_special_option.item_selected.connect(func(i: int) -> void:
		_load_special(_special_option.get_item_text(i)))
	_content.add_child(_special_option)
	_curve_preview = CurvePreviewScript.new()
	_content.add_child(_curve_preview)
	var curve_hint := Label.new()
	curve_hint.text = "黃線=本體高度，藍線=移動距離；紅帶=active。曲線對動畫分段睇對唔對齊。"
	curve_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_content.add_child(curve_hint)
	_special_fields_box = VBoxContainer.new()
	_content.add_child(_special_fields_box)
	var advanced_check := CheckBox.new()
	advanced_check.text = "進階欄位"
	advanced_check.toggled.connect(func(on: bool) -> void:
		_advanced_box.visible = on)
	_content.add_child(advanced_check)
	_advanced_box = VBoxContainer.new()
	_advanced_box.visible = false
	_content.add_child(_advanced_box)
	_build_special_fields()

	var buttons := HBoxContainer.new()
	var save_button := Button.new()
	save_button.text = "💾 Save JSON"
	save_button.pressed.connect(_save)
	buttons.add_child(save_button)
	var revert_button := Button.new()
	revert_button.text = "↩ Revert"
	revert_button.pressed.connect(func() -> void:
		_editor.revert()
		_load_animation(_anim_name)
		_load_special(_special_name)
		_set_status("Reverted to file on disk."))
	buttons.add_child(revert_button)
	_content.add_child(buttons)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_content.add_child(_status)


func _add_spin_row(label_text: String, key: String, min_v: float, max_v: float, step: float) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(80, 0)
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(slider)
	var spin := SpinBox.new()
	spin.min_value = min_v
	spin.max_value = max_v
	spin.step = step
	spin.custom_minimum_size = Vector2(84, 0)
	row.add_child(spin)
	slider.value_changed.connect(func(v: float) -> void:
		if not _updating_ui:
			spin.value = v)
	spin.value_changed.connect(func(v: float) -> void:
		slider.value = v
		_on_spin_changed(key, v))
	_spins[key] = spin
	_content.add_child(row)


# --- Loading / selection ---------------------------------------------------

func _load_character(char_name: String) -> void:
	_editor = JsonEditor.new()
	var err: Error = _editor.load_file(CHARACTERS[char_name])
	if err != OK:
		_set_status("Failed to load %s (error %d)" % [CHARACTERS[char_name], err])
		return
	_texture_cache.clear()
	_anim_option.clear()
	for anim_name: String in _editor.animation_names():
		_anim_option.add_item(anim_name)
	var preferred := "623K" if char_name == "WOO" else "idle"
	var idx: int = _editor.animation_names().find(preferred)
	_anim_option.selected = maxi(0, idx)
	_load_animation(_anim_option.get_item_text(_anim_option.selected))
	_special_option.clear()
	for special_name: String in _editor.special_names():
		_special_option.add_item(special_name)
	var sp_preferred := "smd_623K" if char_name == "WOO" else ""
	var sp_idx: int = _editor.special_names().find(sp_preferred)
	_special_option.selected = maxi(0, sp_idx)
	if _special_option.item_count > 0:
		_load_special(_special_option.get_item_text(_special_option.selected))
	_set_status("Loaded %s — %d animations." % [CHARACTERS[char_name], _anim_option.item_count])


func _load_animation(anim_name: String) -> void:
	_anim_name = anim_name
	_frames = _editor.display_frames(anim_name)
	_frame_list.clear()
	for i: int in _frames.size():
		var frame: Dictionary = _frames[i]
		var label := "logic %d  (sprite %d)" % [
			int(frame.get("logic_frame", 0)), int(frame.get("frame_index", i))]
		var icon := _frame_icon(frame)
		if icon:
			_frame_list.add_item(label, icon)
		else:
			_frame_list.add_item(label)
	_select_frame(0, true)


func _texture_for(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if not _texture_cache.has(path):
		_texture_cache[path] = load(path) if ResourceLoader.exists(path) else null
	return _texture_cache[path]


func _frame_icon(frame: Dictionary) -> Texture2D:
	var tex := _texture_for(str(frame.get("texture", "")))
	if tex == null:
		return null
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = _region_of(frame, tex)
	return atlas


func _region_of(frame: Dictionary, tex: Texture2D) -> Rect2:
	var region: Dictionary = frame.get("region", {})
	if region.is_empty():
		return Rect2(Vector2.ZERO, tex.get_size())
	return Rect2(float(region.get("x", 0)), float(region.get("y", 0)),
		float(region.get("w", 0)), float(region.get("h", 0)))


func _current_logic_frame() -> int:
	if _frames.is_empty():
		return 0
	return int(_frames[_frame_index].get("logic_frame", 0))


func _select_frame(index: int, from_list: bool) -> void:
	if _frames.is_empty():
		return
	_frame_index = clampi(index, 0, _frames.size() - 1)
	if not from_list:
		_frame_list.select(_frame_index)
		_frame_list.ensure_current_is_visible()
	_refresh_preview()
	_refresh_controls()


func _refresh_preview() -> void:
	var frame: Dictionary = _frames[_frame_index]
	var tex := _texture_for(str(frame.get("texture", "")))
	_preview.texture = tex
	_preview.region = _region_of(frame, tex) if tex else Rect2()
	_preview.props = _editor.effective_props(_anim_name, _current_logic_frame())
	_preview.boxes = _editor.boxes_at(_anim_name, _current_logic_frame())
	# Idle ghost: first idle display frame with its own effective props.
	var idle_frames: Array = _editor.display_frames("idle")
	if not idle_frames.is_empty():
		var idle: Dictionary = idle_frames[0]
		var idle_tex := _texture_for(str(idle.get("texture", "")))
		_preview.ghost_texture = idle_tex
		_preview.ghost_region = _region_of(idle, idle_tex) if idle_tex else Rect2()
		_preview.ghost_props = _editor.effective_props("idle", int(idle.get("logic_frame", 0)))
	_preview.refresh()


func _refresh_controls() -> void:
	_updating_ui = true
	var props: Dictionary = _editor.effective_props(_anim_name, _current_logic_frame())
	var scale: Vector2 = props["scale"]
	var offset: Vector2 = props["offset"]
	(_spins["scale_x"] as SpinBox).value = scale.x
	(_spins["scale_y"] as SpinBox).value = scale.y
	(_spins["offset_x"] as SpinBox).value = offset.x
	(_spins["offset_y"] as SpinBox).value = offset.y
	var body_offset: Vector2 = props.get("body_offset", Vector2.ZERO)
	(_spins["body_offset_x"] as SpinBox).value = body_offset.x
	(_spins["body_offset_y"] as SpinBox).value = body_offset.y
	(_spins["rotation_deg"] as SpinBox).value = rad_to_deg(float(props["rotation"]))
	_flip_check.button_pressed = bool(props["flip_h"])
	_updating_ui = false


# --- Editing ---------------------------------------------------------------

func _on_spin_changed(key: String, value: float) -> void:
	if _updating_ui or _frames.is_empty():
		return
	var props: Dictionary = _editor.effective_props(_anim_name, _current_logic_frame())
	match key:
		"scale_x":
			_apply_edit("scale", Vector2(value, (props["scale"] as Vector2).y))
		"scale_y":
			_apply_edit("scale", Vector2((props["scale"] as Vector2).x, value))
		"offset_x":
			_apply_edit("offset", Vector2(value, (props["offset"] as Vector2).y))
		"offset_y":
			_apply_edit("offset", Vector2((props["offset"] as Vector2).x, value))
		"body_offset_x":
			_apply_edit("body_offset", Vector2(value, (props.get("body_offset", Vector2.ZERO) as Vector2).y))
		"body_offset_y":
			_apply_edit("body_offset", Vector2((props.get("body_offset", Vector2.ZERO) as Vector2).x, value))
		"rotation_deg":
			_apply_edit("rotation", deg_to_rad(value))


func _apply_edit(prop: String, value: Variant) -> void:
	if _updating_ui or _frames.is_empty():
		return
	var err: Error = _editor.set_prop(_anim_name, prop, _current_logic_frame(), value)
	if err != OK:
		_set_status("Edit failed (error %d) — JSON structure not recognised." % err)
		return
	_refresh_preview()
	_set_status("Unsaved: %s logic %d %s = %s" % [_anim_name, _current_logic_frame(), prop, str(value)])


func _toggle_play() -> void:
	_playing = not _playing
	_play_accum = 0.0
	_play_button.text = "⏸ Pause" if _playing else "▶ Play"


func _save() -> void:
	var err: Error = _editor.save()
	if err == OK:
		_set_status("Saved %s (backup in user://frame_data_editor_backups)." % _editor.path)
	else:
		_set_status("Save failed (error %d)." % err)


func _set_status(message: String) -> void:
	if _status:
		_status.text = message


# --- Special move editing --------------------------------------------------
# Edits write straight into JSON moves.specials.<name>.data via targeted
# text replacement; Save/Revert above cover sprite + special together.

func _build_special_fields() -> void:
	for spec: Array in SPECIAL_FIELDS:
		var field: String = spec[0]
		var parent_box: VBoxContainer = _advanced_box if bool(spec[5]) else _special_fields_box
		if SPECIAL_BOOL_FIELDS.has(field):
			var check := CheckBox.new()
			check.text = str(spec[1])
			check.toggled.connect(func(on: bool) -> void:
				_apply_special_edit(field, on))
			parent_box.add_child(check)
			_spins["special:" + field] = check
		else:
			_add_special_spin_row(parent_box, str(spec[1]), field,
				float(spec[2]), float(spec[3]), float(spec[4]))


func _add_special_spin_row(parent_box: VBoxContainer, label_text: String,
		field: String, min_v: float, max_v: float, step: float) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(130, 0)
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(slider)
	var spin := SpinBox.new()
	spin.min_value = min_v
	spin.max_value = max_v
	spin.step = step
	spin.custom_minimum_size = Vector2(96, 0)
	row.add_child(spin)
	slider.value_changed.connect(func(v: float) -> void:
		if not _updating_ui:
			spin.value = v)
	spin.value_changed.connect(func(v: float) -> void:
		slider.value = v
		if SPECIAL_INT_FIELDS.has(field):
			_apply_special_edit(field, int(round(v)))
		else:
			_apply_special_edit(field, v))
	_spins["special:" + field] = spin
	parent_box.add_child(row)


func _load_special(special_name: String) -> void:
	if special_name.is_empty():
		return
	_special_name = special_name
	_updating_ui = true
	var data: Dictionary = _editor.get_special(special_name)
	for spec: Array in SPECIAL_FIELDS:
		var field: String = spec[0]
		var control: Variant = _spins.get("special:" + field)
		if control == null:
			continue
		if SPECIAL_BOOL_FIELDS.has(field):
			(control as CheckBox).button_pressed = bool(data.get(field, false))
		else:
			(control as SpinBox).value = float(data.get(field, 0.0))
	_updating_ui = false
	_refresh_curve()


func _refresh_curve() -> void:
	_curve_preview.special = _editor.get_special(_special_name)
	# Matching animation for startup/active/recovery bands: move_id
	# usually equals the animation name (623K, 214K, dp...).
	var move_id := str(_editor.get_special(_special_name).get("move_id", ""))
	var anim: Dictionary = _editor.get_animation(move_id)
	_curve_preview.summary = anim.get("frame_summary", {})
	_curve_preview.refresh()


func _apply_special_edit(field: String, value: Variant) -> void:
	if _updating_ui or _special_name.is_empty():
		return
	var err: Error = _editor.set_special_field(_special_name, field, value)
	if err != OK:
		_set_status("Special edit failed (error %d) — field %s" % [err, field])
		return
	_refresh_curve()
	_set_status("Unsaved: %s %s = %s" % [_special_name, field, str(value)])
