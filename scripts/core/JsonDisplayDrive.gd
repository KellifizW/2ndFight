class_name JsonDisplayDrive extends RefCounted
## JSON display drive adapter (AI-compat B2 slice 2, C2 rework).
##
## AI-compat C2: the display follows the pure snapshot pose.
## LiveShadowCompare applies each step's pose here
## (apply_snapshot_pose) before comparing and writing back, so
## sprite/VFX/boxes switch in the same physics frame the pure
## state flips; the AnimationTree is inactive and nothing reads
## its node or playhead (nodes stay in the scenes for C3 to
## delete). JSON events still dispatch from the player's
## physics poll, reading the pose stored by the previous
## write-back: that is exactly the anim/frame the pure core
## polls at the start of this frame, so live event timing
## (fireball spawn, cancel window) is unchanged.
##
## Pose fields mirror PureFighterSnapshot: display_anim_name /
## display_anim_clip / display_anim_frame drive the sprite;
## display_anim_node / display_anim_box_frame are the combat
## identity boxes and events resolve with (Walk through
## landing, cr_idle through the cr_down sprite transition).

var player  # Player (untyped: avoids class_name cycle)

# Stage 3 優先 3a：JSON 事件調度。
# shadow_json_events 係 JSON 話應該觸發嘅事件，actual_method_events
# 係真正 dispatch 嘅事件記錄，frame test 比對兩者。
var _json_event_dispatcher: JsonEventDispatcher = null
var shadow_json_events: Array = []
var shadow_debug_last_anim: String = ""
var shadow_debug_last_frame: float = -1.0
var shadow_debug_polls: int = 0
# Boxes 影子（Issue #78）：JSON boxes 與 live CollisionShape2D 逐幀比對，只記錄。
var _character_json: CharacterJsonData = null
var box_shadow_mismatches: Array = []
var box_shadow_checks: int = 0
## Last JSON box pose written. Combat overlap reads this
## snapshot so it matches the CollisionShape2D state.
var json_box_anim: String = ""
var json_box_logic_frame: int = 0
## Mirrors of the stored pose for readers that still take a
## clock (HitResponseHandler contact position). Written only
## by apply_snapshot_pose; never advanced locally.
var combat_clock: CombatClock = CombatClock.new()
var landing_clock: CombatClock = CombatClock.new()
## Stored snapshot pose (see header). Defaults are the spawn
## pose so the first frames render idle before the first step.
var display_anim_name: String = "Walk"
var display_anim_clip: String = "idle"
var display_anim_frame: int = 0
var display_anim_pos: float = 0.0
var display_anim_blend: float = 0.0
var display_anim_node: String = "Walk"
var display_anim_box_frame: int = 0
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


func get_character_json() -> CharacterJsonData:
	if _character_json == null:
		_character_json = CharacterJsonData.load_for_character(player.character_id)
	return _character_json


## C2 entry point: store the pure pose and drive sprite, VFX
## and boxes from it immediately (same physics frame as the
## pure step, before render).
func apply_snapshot_pose(snap: PureFighterSnapshot) -> void:
	display_anim_name = snap.anim_name
	display_anim_clip = snap.anim_clip
	display_anim_frame = snap.anim_frame
	display_anim_pos = snap.anim_pos
	display_anim_blend = snap.anim_blend
	display_anim_node = snap.anim_node
	display_anim_box_frame = snap.anim_box_frame
	_drive_stored_pose()


## Back to the spawn pose (world reset). The next write-back
## applies the resynced pure pose anyway; this keeps the reset
## frame itself from showing the pre-reset clip.
func reset_pose() -> void:
	display_anim_name = "Walk"
	display_anim_clip = "idle"
	display_anim_frame = 0
	display_anim_pos = 0.0
	display_anim_blend = 0.0
	display_anim_node = "Walk"
	display_anim_box_frame = 0
	_drive_stored_pose()


func _drive_stored_pose() -> void:
	if get_character_json() == null:
		return
	combat_clock.clip = display_anim_node
	combat_clock.logic_frame = float(display_anim_box_frame)
	if display_anim_name == "landing":
		landing_clock.clip = "landing"
		landing_clock.logic_frame = float(display_anim_frame)
	else:
		landing_clock.clip = ""
		landing_clock.logic_frame = 0.0
	json_box_anim = display_anim_node
	json_box_logic_frame = display_anim_box_frame
	_drive_sprite(display_anim_clip, display_anim_frame)
	_drive_vfx(display_anim_clip, display_anim_frame)
	_poll_box_shadow(display_anim_node, display_anim_box_frame)


# ── JSON 事件 dispatch（player physics poll，讀上一幀 pose）──
func _poll_json_event_shadow() -> void:
	if _json_event_dispatcher == null:
		var json_data: CharacterJsonData = get_character_json()
		if json_data == null:
			return
		_json_event_dispatcher = JsonEventDispatcher.new(json_data)
	# Stored pose is end of last frame = the anim/frame the pure
	# core polls at the start of this frame (see header).
	shadow_debug_last_anim = display_anim_node
	shadow_debug_last_frame = float(display_anim_box_frame)
	shadow_debug_polls += 1
	for ev: Dictionary in _json_event_dispatcher.poll(
			display_anim_node, float(display_anim_box_frame)):
		ev["physics_frame"] = Engine.get_physics_frames()
		shadow_json_events.append(ev)
		# Stage 3 優先 3b：JSON 事件正式 dispatch，method tracks 已刪除。
		var method_name: String = str(ev.get("method", ""))
		if method_name != "" and player.has_method(method_name):
			player.callv(method_name, ev.get("args", []))


## Re-drive boxes from the stored pose (HitCombat idle flush,
## test_56). Name kept from the tree era; no tree is read.
func drive_json_boxes_from_animation_state() -> void:
	if get_character_json() == null:
		return
	json_box_anim = display_anim_node
	json_box_logic_frame = display_anim_box_frame
	_poll_box_shadow(display_anim_node, display_anim_box_frame)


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


## Re-apply the stored sprite/VFX pose. Hitstop calls this at
## freeze start so the defender's hit pose (already applied by
## write-back) is what stays frozen, jitter aside.
func sync_json_sprite_from_animation_state() -> void:
	if get_character_json() == null:
		return
	_drive_sprite(display_anim_clip, display_anim_frame)
	_drive_vfx(display_anim_clip, display_anim_frame)


func json_clip_length_seconds(clip_name: String) -> float:
	var json_data: CharacterJsonData = get_character_json()
	if json_data == null or clip_name == "":
		return 0.0
	return json_data.get_animation_length_seconds(clip_name)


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


func _drive_sprite(clip_name: String, logic_frame: int) -> void:
	if _character_json == null:
		return
	# C2: clip/frame come from the pure snapshot pose (Walk blend
	# and case aliases already resolved there). During hitstop the
	# pure pose stops advancing, so the sprite stays frozen.
	# Reset only when the clip changes. Hitstop jitter writes sprite
	# offset every frame; wiping it on every drive would cancel the shake.
	if clip_name != _last_sprite_clip:
		_reset_sprite_pose_for_clip()
		_last_sprite_clip = clip_name
	var anim: Dictionary = _character_json.get_animation(clip_name)
	var tracks: Dictionary = anim.get("sprite_tracks", {}) as Dictionary
	_apply_sprite_tracks(player.get_node_or_null("AnimatedSprite2D"), tracks.get("animated_sprite", {}), logic_frame)
	_apply_sprite_tracks(player.get_node_or_null("Sprite2D"), tracks.get("sprite2d", {}), logic_frame)


func _drive_vfx(clip_name: String, logic_frame: int) -> void:
	if get_character_json() == null:
		return
	if player.get_node_or_null("spawnfire") == null:
		return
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
