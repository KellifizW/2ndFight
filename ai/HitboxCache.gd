class_name HitboxCache extends Node

# ============================================================
# HITBOX CACHE SYSTEM
# ============================================================
# Loads hitbox / hurtbox / throw sizes from character JSON.
# AI threat and range checks query this cache. AnimationPlayer clips
# and scene CollisionShape2D nodes are not the source of truth.

class HitboxData:
	var size: Vector2 = Vector2.ZERO
	var position: Vector2 = Vector2.ZERO
	var offset: Vector2 = Vector2.ZERO
	var attack_name: String = ""
	var character_id: String = ""

	func _to_string() -> String:
		return "HitboxData(size=%s, pos=%s, offset=%s, attack=%s, char=%s)" % [
			size, position, offset, attack_name, character_id
		]


class HurtboxData:
	var size: Vector2 = Vector2.ZERO
	var position: Vector2 = Vector2.ZERO
	var character_id: String = ""

	func _to_string() -> String:
		return "HurtboxData(size=%s, pos=%s, char=%s)" % [size, position, character_id]


var hitbox_cache: Dictionary = {}
var hurtbox_cache: Dictionary = {}
var is_initialized: bool = false

@export var debug_mode: bool = false
@export var enable_lazy_loading: bool = true

var lazy_loading_enabled: bool = false
var characters_to_cache: Array[String] = []
var cache_progress: int = 0
var players_to_scan: Array = []

const KNOWN_CHARACTERS: Array[String] = ["DAV", "DEN", "WOO", "FIREN"]
const ATTACK_ANIMATIONS: Array[String] = [
	"st_lp", "st_mp", "st_hp", "st_lk", "st_mk", "st_hk",
	"cr_lp", "cr_mp", "cr_hp", "cr_lk", "cr_mk", "cr_hk",
	"jump_mp", "jump_mk",
]


func _ready() -> void:
	if debug_mode:
		Debug.log("\n[HITBOX CACHE] 開始初始化...")
	_initialize_cache()


func _initialize_cache() -> void:
	var start_time: int = Time.get_ticks_msec()
	characters_to_cache.clear()
	for char_id in KNOWN_CHARACTERS:
		characters_to_cache.append(char_id)

	if enable_lazy_loading:
		lazy_loading_enabled = true
		cache_progress = 0
		if debug_mode:
			Debug.log("[HITBOX CACHE] 延迟加载已啟用，將分幀載入 %d 個角色 JSON" % characters_to_cache.size())
		call_deferred("_lazy_load_next_character")
	else:
		for char_id in characters_to_cache:
			_load_character_from_json(char_id)
		is_initialized = true
		if debug_mode:
			var elapsed: int = Time.get_ticks_msec() - start_time
			Debug.log("[HITBOX CACHE] 初始化完成！耗時: %d ms" % elapsed)
			Debug.log("[HITBOX CACHE] 快取統計:")
			Debug.log("  📦 Hitbox 數據: %d 條" % hitbox_cache.size())
			Debug.log("  📦 Hurtbox 數據: %d 條" % hurtbox_cache.size())


func _lazy_load_next_character() -> void:
	if cache_progress >= characters_to_cache.size():
		is_initialized = true
		lazy_loading_enabled = false
		if debug_mode:
			Debug.log("[HITBOX CACHE] 延迟加載完成！")
			Debug.log("[HITBOX CACHE] 快取統計:")
			Debug.log("  📦 Hitbox 數據: %d 條" % hitbox_cache.size())
			Debug.log("  📦 Hurtbox 數據: %d 條" % hurtbox_cache.size())
		return

	_load_character_from_json(characters_to_cache[cache_progress])
	cache_progress += 1
	call_deferred("_lazy_load_next_character")


func _load_character_from_json(character_id: String) -> void:
	var json_data: CharacterJsonData = CharacterJsonData.load_for_character(character_id)
	if json_data == null:
		if debug_mode:
			Debug.log("[HITBOX CACHE] ⚠️ 無法載入角色 JSON: %s" % character_id)
		return

	if debug_mode:
		Debug.log("\n[HITBOX CACHE] 載入角色 JSON: %s" % character_id)

	_cache_hurtbox_from_json(json_data, character_id)
	for attack_name in ATTACK_ANIMATIONS:
		_cache_attack_hitbox_from_json(json_data, character_id, attack_name, "hitbox")
	_cache_attack_hitbox_from_json(json_data, character_id, "throw_enter", "throw_hit")


func _cache_hurtbox_from_json(json_data: CharacterJsonData, character_id: String) -> void:
	var box: Dictionary = json_data.get_box_at_frame("idle", "hurtbox", 0)
	var hurtbox_data := HurtboxData.new()
	hurtbox_data.character_id = character_id
	hurtbox_data.size = box.get("size", Vector2.ZERO)
	hurtbox_data.position = box.get("position", Vector2.ZERO)
	if hurtbox_data.size == Vector2.ZERO:
		hurtbox_data.size = Vector2(100, 200)
	hurtbox_cache[character_id] = hurtbox_data
	if debug_mode:
		Debug.log("  ✅ Hurtbox: size=%s, pos=%s" % [hurtbox_data.size, hurtbox_data.position])


func _cache_attack_hitbox_from_json(
		json_data: CharacterJsonData,
		character_id: String,
		attack_name: String,
		box_name: String
	) -> void:
	var size := Vector2.ZERO
	var position := Vector2.ZERO
	var found: bool = false

	var windows: Array = json_data.get_active_windows(attack_name, box_name)
	for window_var: Variant in windows:
		var window: Dictionary = window_var as Dictionary
		var window_size: Vector2 = _vector2_from_variant(window.get("size", null))
		if window_size != Vector2.ZERO:
			size = window_size
			position = _vector2_from_variant(window.get("position", null))
			found = true
			break

	if not found:
		var length: int = json_data.get_animation_length_logic_frames(attack_name)
		var frame: int = 0
		while frame <= length:
			var box: Dictionary = json_data.get_box_at_frame(attack_name, box_name, frame)
			var box_size: Vector2 = box.get("size", Vector2.ZERO)
			if bool(box.get("active", false)) and box_size != Vector2.ZERO:
				size = box_size
				position = box.get("position", Vector2.ZERO)
				found = true
				break
			frame += 1

	if not found:
		return

	var hitbox_data := HitboxData.new()
	hitbox_data.size = size
	hitbox_data.position = position
	hitbox_data.attack_name = attack_name
	hitbox_data.character_id = character_id
	hitbox_cache["%s:%s" % [character_id, attack_name]] = hitbox_data
	if debug_mode:
		Debug.log("    ✅ %s: size=%s, pos=%s" % [attack_name, size, position])


func _vector2_from_variant(raw: Variant) -> Vector2:
	if typeof(raw) == TYPE_VECTOR2:
		return raw
	if typeof(raw) == TYPE_ARRAY:
		var arr: Array = raw as Array
		if arr.size() >= 2:
			return Vector2(float(arr[0]), float(arr[1]))
	return Vector2.ZERO


func get_hitbox_data(character_id: String, attack_name: String) -> HitboxData:
	var cache_key = "%s:%s" % [character_id, attack_name]
	if cache_key in hitbox_cache:
		return hitbox_cache[cache_key]
	var default_data = HitboxData.new()
	default_data.size = Vector2(50, 50)
	default_data.attack_name = attack_name
	default_data.character_id = character_id
	return default_data


func get_hurtbox_data(character_id: String) -> HurtboxData:
	if character_id in hurtbox_cache:
		return hurtbox_cache[character_id]
	var default_data = HurtboxData.new()
	default_data.size = Vector2(100, 200)
	default_data.character_id = character_id
	return default_data


func check_hitbox_collision(
	attacker_pos: Vector2,
	attacker_char_id: String,
	attack_name: String,
	target_pos: Vector2,
	target_char_id: String,
	attacker_facing: float = 1.0
) -> bool:
	var hitbox = get_hitbox_data(attacker_char_id, attack_name)
	var hurtbox = get_hurtbox_data(target_char_id)

	var hitbox_world_pos = attacker_pos + hitbox.position * Vector2(attacker_facing, 1.0)
	var hitbox_half_size = hitbox.size / 2.0
	var hitbox_min = hitbox_world_pos - hitbox_half_size
	var hitbox_max = hitbox_world_pos + hitbox_half_size

	var hurtbox_world_pos = target_pos + hurtbox.position
	var hurtbox_half_size = hurtbox.size / 2.0
	var hurtbox_min = hurtbox_world_pos - hurtbox_half_size
	var hurtbox_max = hurtbox_world_pos + hurtbox_half_size

	var collision = (
		hitbox_min.x <= hurtbox_max.x and hitbox_max.x >= hurtbox_min.x and
		hitbox_min.y <= hurtbox_max.y and hitbox_max.y >= hurtbox_min.y
	)
	return collision


func get_attack_range(character_id: String, attack_name: String) -> float:
	var hitbox = get_hitbox_data(character_id, attack_name)
	var hitbox_center = hitbox.position.x
	var hitbox_half_width = hitbox.size.x / 2.0
	var max_reach = abs(hitbox_center) + hitbox_half_width
	return max_reach


func get_throw_range(character_id: String) -> float:
	var throw_hitbox = get_hitbox_data(character_id, "throw_enter")
	var throw_center = throw_hitbox.position.x
	var throw_half_width = throw_hitbox.size.x / 2.0
	var max_reach = abs(throw_center) + throw_half_width
	return max_reach


func check_throw_collision(
	attacker_pos: Vector2,
	attacker_char_id: String,
	target_pos: Vector2,
	target_char_id: String,
	attacker_facing: float = 1.0
) -> bool:
	return check_hitbox_collision(attacker_pos, attacker_char_id, "throw_enter", target_pos, target_char_id, attacker_facing)


func print_cache_summary() -> void:
	Debug.log("\n[HITBOX CACHE] 快取摘要:")
	Debug.log("============================================================")
	Debug.log("\n📦 Hurtbox 數據:")
	for character_id in hurtbox_cache:
		var data = hurtbox_cache[character_id]
		Debug.log("  %s: %s" % [character_id, data])
	Debug.log("\n📦 Hitbox 數據:")
	for cache_key in hitbox_cache:
		var data = hitbox_cache[cache_key]
		Debug.log("  %s: %s" % [cache_key, data])
	Debug.log("============================================================")


func force_refresh() -> void:
	hitbox_cache.clear()
	hurtbox_cache.clear()
	is_initialized = false
	lazy_loading_enabled = false
	_initialize_cache()
