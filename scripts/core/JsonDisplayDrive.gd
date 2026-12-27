class_name JsonDisplayDrive extends RefCounted
## JSON display drive adapter (AI-compat B2 slice 2).
##
## Extracted verbatim from player.gd: JSON event dispatch, box drive,
## sprite/VFX drive and the combat/landing clocks. Pure move, behaviour
## unchanged: call timing, side-effect order and the Player-facing API
## (wrappers + property forwarding in player.gd) are preserved.
## Display only; pure drive is the only path (escape hatch retired).

var player  # Player (untyped: avoids class_name cycle)

# Stage 3 優先 3a：JSON 事件影子調度。
# shadow_json_events 係 JSON 話應該觸發嘅事件，actual_method_events
# 係 AnimationPlayer method track 真正觸發嘅事件，frame test 比對兩者。
var _json_event_dispatcher: JsonEventDispatcher = null
var shadow_json_events: Array = []
var shadow_debug_last_anim: String = ""
var shadow_debug_last_frame: float = -1.0
var shadow_debug_polls: int = 0
# Boxes 影子（Issue #78）：JSON boxes 與 live .tscn 軌道逐幀比對，只記錄。
var _character_json: CharacterJsonData = null
var box_shadow_mismatches: Array = []
var box_shadow_checks: int = 0
## Last JSON box pose written by JsonBoxDriver. Combat overlap reads this
## snapshot so it matches the CollisionShape2D state Area2D used to flush.
var json_box_anim: String = ""
var json_box_logic_frame: int = 0
## JSON combat clock. Events, boxes, sprites, and VFX read this instead of
## the AnimationTree playhead. AnimationTree remains a display shell.
var combat_clock: CombatClock = CombatClock.new()
var landing_clock: CombatClock = CombatClock.new()
var _combat_clock_started: bool = false
# Scene rest pose for JSON sprite drive. Clips such as air_reset write
# rotation / flip_h; later clips often omit those tracks, so the drive
# must restore the rest pose before applying the current clip.
var _sprite_rest_captured: bool = false
var _anim_sprite_rest_scale: Vector2 = Vector2.ONE
var _anim_sprite_rest_offset: Vector2 = Vector2.ZERO
var _anim_sprite_rest_position: Vector2 = Vector2.ZERO
var _sprite2d_rest_scale: Vector2 = Vector2.ONE
var _sprite2d_rest_offset: Vector2 = Vector2.ZERO
var _sprite2d_rest_position: Vector2 = Vector2.ZERO
var _last_sprite_clip: String = ""
const BOX_NODE_PATHS: Dictionary = {
	"hitbox": "Hitbox/HitShape",
	"hurtbox": "Hurtbox/HurtShape",
	"attack_hurtbox": "Hurtbox/AttackHurtShape",
	"proximitybox": "Proximitybox/ProxShape",
	"pushbox": "Pushbox",
	"throw_hit": "ThrowBox/ThrowHit",
	"throw_hurt": "ThrowBox/ThrowHurt",
}


func _init(owner) -> void:
	player = owner


# ── Stage 3 優先 3a：JSON 事件影子調度 ──
func _poll_json_event_shadow() -> void:
	if _json_event_dispatcher == null:
		var json_data: CharacterJsonData = CharacterJsonData.load_for_character(player.character_id)
		if json_data == null:
			return
		_character_json = json_data
		_json_event_dispatcher = JsonEventDispatcher.new(json_data)
	# Match the old playhead sample: apply clip changes first, poll events
	# on the current logic frame, then advance for the next sample.
	sync_combat_clock(false)
	var pose: Dictionary = combat_clock.pose()
	var anim_name: String = str(pose.get("anim", ""))
	if anim_name != "":
		var logic_frame: float = float(pose.get("logic_frame", 0.0))
		shadow_debug_last_anim = anim_name
		shadow_debug_last_frame = logic_frame
		shadow_debug_polls += 1
		_drive_vfx_for_current_pose()
		for ev: Dictionary in _json_event_dispatcher.poll(anim_name, logic_frame):
			ev["physics_frame"] = Engine.get_physics_frames()
			shadow_json_events.append(ev)
			# Stage 3 優先 3b：JSON 事件正式 dispatch，method tracks 已刪除。
			var method_name: String = str(ev.get("method", ""))
			if method_name != "" and player.has_method(method_name):
				player.callv(method_name, ev.get("args", []))
		_drive_sprite_for_current_pose()
	sync_combat_clock(true)


## Boxes follow the AnimationTree pose. The tree uses IDLE callback mode, so
## this runs from JsonBoxDriver._process after the tree has updated.
func get_character_json() -> CharacterJsonData:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(player.character_id)
	return _character_json


func drive_json_boxes_from_animation_state() -> void:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(player.character_id)
	if _character_json == null:
		return
	sync_combat_clock(false)
	var pose: Dictionary = combat_clock.pose()
	var anim_name: String = str(pose.get("anim", ""))
	if anim_name == "":
		return
	var logic_frame: int = int(pose.get("frame", 0))
	json_box_anim = anim_name
	json_box_logic_frame = logic_frame
	_poll_box_shadow(anim_name, logic_frame)


func _poll_box_shadow(anim_name: String, logic_frame: int) -> void:
	if _character_json == null:
		return
	for box_name: String in BOX_NODE_PATHS:
		var node: CollisionShape2D = player.get_node_or_null(BOX_NODE_PATHS[box_name]) as CollisionShape2D
		if node == null:
			continue
		var expected: Dictionary = _character_json.get_box_at_frame(anim_name, box_name, logic_frame)
		# Boxes 切換：JSON 正式驅動，.tscn box tracks 已刪除。
		_drive_box(node, expected)
		# Golden trace records not disabled, even when the scene default
		# HitShape has no rectangle (DAV idle/walk).
		var live_active: bool = not node.disabled
		box_shadow_checks += 1
		if bool(expected.get("active", false)) != live_active:
			_record_box_mismatch(anim_name, logic_frame, box_name, "active", expected.get("active"), live_active)
			continue
		if not live_active:
			continue
		var expected_pos: Vector2 = expected.get("position", Vector2.ZERO)
		if node.position.distance_to(expected_pos) > 0.01:
			_record_box_mismatch(anim_name, logic_frame, box_name, "position", expected_pos, node.position)
		var rect: RectangleShape2D = node.shape as RectangleShape2D
		var expected_size: Vector2 = expected.get("size", Vector2.ZERO)
		if rect != null and expected_size != Vector2.ZERO and rect.size.distance_to(expected_size) > 0.01:
			_record_box_mismatch(anim_name, logic_frame, box_name, "size", expected_size, rect.size)


func _drive_box(node: CollisionShape2D, expected: Dictionary) -> void:
	# Old box tracks kept writing position while the shape was disabled.
	# Golden trace compares hitbox_x/y on those inactive frames too.
	node.position = expected.get("position", node.position)
	if not bool(expected.get("active", false)):
		node.disabled = true
		return
	node.disabled = false
	var expected_size: Vector2 = expected.get("size", Vector2.ZERO)
	var shape_id: String = str(expected.get("shape_id", ""))
	if expected_size != Vector2.ZERO:
		var rect: RectangleShape2D = node.shape as RectangleShape2D
		if rect == null:
			rect = RectangleShape2D.new()
			node.shape = rect
		if rect.size != expected_size:
			rect.size = expected_size
	elif shape_id == "":
		# Scene default with no shape (DAV idle HitShape): keep the node
		# enabled, but drop any leftover attack rectangle.
		node.shape = null

## Apply the JSON sprite for the current combat-clock pose.
## Hitstop calls this after advance(0) so the flushed hit pose is visible
## on the same frame the tree freezes.
func sync_json_sprite_from_animation_state() -> void:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(player.character_id)
	if _character_json == null:
		return
	sync_combat_clock(false)
	_drive_sprite_for_current_pose()
	_drive_vfx_for_current_pose()


func _ensure_json_box_driver() -> void:
	if player.animation_tree == null or player.has_node("JsonBoxDriver"):
		return
	var driver: Node = _JsonBoxDriver.new()
	driver.name = "JsonBoxDriver"
	driver.player = player
	player.add_child(driver)
	player.move_child(driver, player.animation_tree.get_index() + 1)


class _JsonBoxDriver extends Node:
	var player  # Player (untyped: avoids class_name cycle)

	func _process(_delta: float) -> void:
		# AnimationTree uses IDLE callback mode, so the pose used by the
		# golden-trace snapshot is the one written on the idle frame.
		if player != null:
			player.sync_combat_clock(false)
			player.drive_json_boxes_from_animation_state()


func _drive_sprite_for_current_pose() -> void:
	var pose: Dictionary = _sprite_playback_pose()
	if pose.is_empty():
		return
	_drive_sprite(str(pose.get("anim", "")), int(pose.get("frame", 0)))
	_drive_vfx(str(pose.get("anim", "")), int(pose.get("frame", 0)))


## Landing turns AnimationTree off and plays AnimationPlayer directly.
## Sprite drive must follow the landing clip clock; the inactive tree still
## reports the previous node (often Walk), which would show idle instead
## of the landing pose.
func _sprite_playback_pose() -> Dictionary:
	var pose: Dictionary = landing_clock.pose() if _landing_display_active() else combat_clock.pose()
	if str(pose.get("anim", "")) == "":
		return {}
	return pose


func _landing_display_active() -> bool:
	return player.animation_tree != null and not player.animation_tree.active \
		and player.animation_player != null and str(player.animation_player.current_animation) != ""


## Clip identity still comes from the display shell. Timing does not.
func _combat_display_clip() -> String:
	if player.animation_state == null:
		return combat_clock.clip
	return str(player.animation_state.get_current_node())


func json_clip_length_seconds(clip_name: String) -> float:
	var json_data: CharacterJsonData = get_character_json()
	if json_data == null or clip_name == "":
		return 0.0
	return json_data.get_animation_length_seconds(clip_name)


func sync_combat_clock(advance: bool) -> void:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(player.character_id)
	var clip_name: String = _combat_display_clip()
	if clip_name != "":
		if not _combat_clock_started or clip_name != combat_clock.clip:
			var length_clip: String = _json_clip_for_tree_node(clip_name)
			combat_clock.start(clip_name, _character_json, length_clip)
			_combat_clock_started = true
		elif advance and not player._is_in_hitstop():
			var ticks: float = float(Engine.physics_ticks_per_second)
			if ticks <= 0.0:
				ticks = 120.0
			combat_clock.advance(60.0 / ticks)
	_sync_landing_clock(advance)


func _sync_landing_clock(advance: bool) -> void:
	if not _landing_display_active():
		if landing_clock.clip != "":
			landing_clock.clip = ""
			landing_clock.logic_frame = 0.0
		return
	var clip_name: String = str(player.animation_player.current_animation)
	if clip_name != landing_clock.clip:
		landing_clock.start(clip_name, _character_json, clip_name)
	elif advance and not player._is_in_hitstop():
		var ticks: float = float(Engine.physics_ticks_per_second)
		if ticks <= 0.0:
			ticks = 120.0
		landing_clock.advance(60.0 / ticks)


func _capture_sprite_rest_pose() -> void:
	if _sprite_rest_captured:
		return
	var anim_sprite: Node = player.get_node_or_null("AnimatedSprite2D")
	if anim_sprite:
		_anim_sprite_rest_scale = anim_sprite.scale
		_anim_sprite_rest_offset = anim_sprite.offset
		_anim_sprite_rest_position = anim_sprite.position
	var sprite_2d: Node = player.get_node_or_null("Sprite2D")
	if sprite_2d:
		_sprite2d_rest_scale = sprite_2d.scale
		_sprite2d_rest_offset = sprite_2d.offset
		_sprite2d_rest_position = sprite_2d.position
	_sprite_rest_captured = true


func _reset_sprite_pose_for_clip() -> void:
	_capture_sprite_rest_pose()
	var anim_sprite: Node = player.get_node_or_null("AnimatedSprite2D")
	if anim_sprite:
		anim_sprite.rotation = 0.0
		anim_sprite.flip_h = false
		anim_sprite.flip_v = false
		anim_sprite.scale = _anim_sprite_rest_scale
		anim_sprite.offset = _anim_sprite_rest_offset
		anim_sprite.position = _anim_sprite_rest_position
	var sprite_2d: Node = player.get_node_or_null("Sprite2D")
	if sprite_2d:
		sprite_2d.rotation = 0.0
		sprite_2d.flip_h = false
		sprite_2d.flip_v = false
		sprite_2d.scale = _sprite2d_rest_scale
		sprite_2d.offset = _sprite2d_rest_offset
		sprite_2d.position = _sprite2d_rest_position


func _drive_sprite(anim_name: String, logic_frame: int) -> void:
	if _character_json == null:
		return
	# Sprite pose follows the AnimationTree playhead. When hitstop sets
	# process_mode = DISABLED, that playhead stays put, so the JSON sprite
	# stays on the frozen frame instead of advancing on its own clock.
	# Tree node names are not JSON clip names: Walk is a blend of idle /
	# move_f / move_b, and Dash / Jump_* differ from dash / jump_* only
	# by case. Looking up the raw node name leaves idle, walk, dash, and
	# jump sprites frozen on the scene default or the previous attack pose.
	var clip_name: String = _json_clip_for_tree_node(anim_name)
	# Reset only when the clip changes. Hitstop jitter writes sprite
	# offset every frame; wiping it on every drive would cancel the shake.
	if clip_name != _last_sprite_clip:
		_reset_sprite_pose_for_clip()
		_last_sprite_clip = clip_name
	var anim: Dictionary = _character_json.get_animation(clip_name)
	var tracks: Dictionary = anim.get("sprite_tracks", {}) as Dictionary
	_apply_sprite_tracks(player.get_node_or_null("AnimatedSprite2D"), tracks.get("animated_sprite", {}), logic_frame)
	_apply_sprite_tracks(player.get_node_or_null("Sprite2D"), tracks.get("sprite2d", {}), logic_frame)


func _drive_vfx_for_current_pose() -> void:
	var pose: Dictionary = _sprite_playback_pose()
	if pose.is_empty():
		return
	_drive_vfx(str(pose.get("anim", "")), int(pose.get("frame", 0)))


func _drive_vfx(anim_name: String, logic_frame: int) -> void:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(player.character_id)
	if _character_json == null:
		return
	if player.get_node_or_null("spawnfire") == null:
		return
	var clip_name: String = _json_clip_for_tree_node(anim_name)
	_apply_vfx_node("spawnfire/ball", clip_name, logic_frame)
	_apply_vfx_node("spawnfire/tail", clip_name, logic_frame)


func _apply_vfx_node(node_path: String, clip_name: String, logic_frame: int) -> void:
	var node: Node = player.get_node_or_null(node_path)
	if node == null or _character_json == null:
		return
	var props: Dictionary = _character_json.get_vfx_props_at_frame(clip_name, node_path, logic_frame)
	if props.has("position"):
		var pos_raw: Variant = props["position"]
		if typeof(pos_raw) == TYPE_ARRAY:
			var pos_arr: Array = pos_raw as Array
			if pos_arr.size() >= 2:
				node.set("position", Vector2(float(pos_arr[0]), float(pos_arr[1])))
	if props.has("one_shot"):
		node.set("one_shot", bool(props["one_shot"]))
	if props.has("emitting"):
		node.set("emitting", bool(props["emitting"]))


## Map an AnimationTree state-machine node onto the character JSON clip
## that actually holds sprite_tracks. Combat / golden-trace still read the
## tree node name; only the sprite drive needs the clip alias.
func _json_clip_for_tree_node(tree_node: String) -> String:
	if tree_node == "Walk":
		var blend: float = 0.0
		if player.animation_tree:
			blend = float(player.animation_tree.get("parameters/Walk/blend_position"))
		# Blend points sit at -1 / 0 / 1. Scene defaults can be a small
		# non-zero leftover (DAV/WOO store about -0.16), which is still idle.
		if blend >= 0.5:
			return "move_f"
		if blend <= -0.5:
			return "move_b"
		return "idle"
	match tree_node:
		"Dash":
			return "dash"
		"Backdash":
			return "backdash"
		"Jump_F":
			return "jump_f"
		"Jump_B":
			return "jump_b"
		"Jump_V":
			return "jump_v"
		_:
			return tree_node


func _apply_sprite_tracks(node: Node, props: Dictionary, logic_frame: int) -> void:
	if node == null:
		return
	for prop: String in props:
		var chosen: Variant = null
		var found: bool = false
		for key_var: Variant in props[prop]:
			var key: Dictionary = key_var as Dictionary
			if int(key.get("frame", 0)) <= logic_frame:
				chosen = key.get("value")
				found = true
			else:
				break
		if not found:
			continue
		if prop == "body_offset":
			# Whole-character display displacement in game px (edited
			# via frame_data_editor Body Offset): sprite node position
			# on top of the physics body. Boxes/physics unchanged.
			if chosen is Array and (chosen as Array).size() == 2:
				var rest: Vector2 = _anim_sprite_rest_position \
					if node.name == "AnimatedSprite2D" else _sprite2d_rest_position
				node.set("position", rest + Vector2(float(chosen[0]), float(chosen[1])))
			continue
		if chosen is Array and (chosen as Array).size() == 2:
			var arr: Array = chosen as Array
			if prop == "frame_coords":
				node.set(prop, Vector2i(int(arr[0]), int(arr[1])))
			else:
				node.set(prop, Vector2(float(arr[0]), float(arr[1])))
		else:
			node.set(prop, chosen)

func _record_box_mismatch(anim_name: String, logic_frame: int, box_name: String, field: String, expected: Variant, live: Variant) -> void:
	if box_shadow_mismatches.size() < 50:
		box_shadow_mismatches.append({
			"anim": anim_name, "logic_frame": logic_frame, "box": box_name,
			"field": field, "expected": str(expected), "live": str(live),
			"physics_frame": Engine.get_physics_frames(),
		})
