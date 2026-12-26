class_name InputSampler
extends RefCounted
## Shell sampler: keyboard, TouchControls.action_press, and test
## Input.action_press all land in Godot's Input singleton. Combat code
## reads this mapping and never calls Input.is_action_* / is_key_pressed.

const ATTACK_BUTTONS: Array[String] = [
	"st_lp", "st_mp", "st_hp", "st_lk", "st_mk", "st_hk",
]
const HOLD_ACTIONS: Array[String] = [
	"move_right", "move_left", "jump", "crouch",
	"st_lp", "st_mp", "st_hp", "st_lk", "st_mk", "st_hk",
]
const JUST_ACTIONS: Array[String] = [
	"jump", "spmove1", "spmove2", "spmove3",
	"st_lp", "st_mp", "st_hp", "st_lk", "st_mk", "st_hk",
]


static func seat_suffix(seat: String) -> String:
	return "_p2" if seat == "player_b" else ""


static func action_pressed(seat: String, action_base: String) -> bool:
	return Input.is_action_pressed(action_base + seat_suffix(seat))


static func action_just_pressed(seat: String, action_base: String) -> bool:
	return Input.is_action_just_pressed(action_base + seat_suffix(seat))


static func super_just_pressed(seat: String) -> bool:
	var super_action := "super" + seat_suffix(seat)
	return InputMap.has_action(super_action) and Input.is_action_just_pressed(super_action)


## Legacy super shortcut. Player.get_input() used KEY_P held for every
## human seat; keep that mapping here so combat no longer reads the key.
static func super_key_held() -> bool:
	return Input.is_key_pressed(KEY_P)


## One physics-frame device snapshot for a seat. Keyboard, touch, and
## golden-trace scripts all feed Godot Input, so they share this sample.
static func sample_device(seat: String) -> Dictionary:
	var held := {}
	var just := {}
	for action_base in HOLD_ACTIONS:
		held[action_base] = action_pressed(seat, action_base)
	for action_base in JUST_ACTIONS:
		just[action_base] = action_just_pressed(seat, action_base)
	just["super"] = super_just_pressed(seat)
	return {
		"seat": seat,
		"held": held,
		"just": just,
		"super_key_held": super_key_held(),
	}


static func held_flag(sample: Dictionary, action_base: String) -> bool:
	var held: Dictionary = sample.get("held", {})
	return bool(held.get(action_base, false))


static func just_flag(sample: Dictionary, action_base: String) -> bool:
	var just: Dictionary = sample.get("just", {})
	return bool(just.get(action_base, false))
