class_name InputFrame
extends RefCounted
## Per-physics-frame combat input shared by keyboard, touch, AI, and tests.
##
## Device shells sample into this shape. Player.get_input() returns the
## dictionary form so existing combat and frame tests keep the same keys.

var input_dir: int = 0
var crouch_pressed: bool = false
var jump_pressed: bool = false
var st_lp_pressed: bool = false
var st_mp_pressed: bool = false
var st_hp_pressed: bool = false
var st_lk_pressed: bool = false
var st_mk_pressed: bool = false
var st_hk_pressed: bool = false
var throw_pressed: bool = false
var attack_type: String = "none"
var character_id: String = "UNKNOWN"
var spm1_pressed: bool = false
var spm2_pressed: bool = false
var spm3_pressed: bool = false
var fireballL_pressed: bool = false
var fireballM_pressed: bool = false
var fireballH_pressed: bool = false
var super_pressed: bool = false
var dp_pressed: bool = false
var sp214k_pressed: bool = false
var sp623k_pressed: bool = false
var dash_pressed: bool = false
var backdash_pressed: bool = false
var p100_pressed: bool = false
var extras: Dictionary = {}

const KNOWN_KEYS: Array[String] = [
	"input_dir",
	"crouch_pressed",
	"jump_pressed",
	"st_lp_pressed",
	"st_mp_pressed",
	"st_hp_pressed",
	"st_lk_pressed",
	"st_mk_pressed",
	"st_hk_pressed",
	"throw_pressed",
	"attack_type",
	"character_id",
	"spm1_pressed",
	"spm2_pressed",
	"spm3_pressed",
	"fireballL_pressed",
	"fireballM_pressed",
	"fireballH_pressed",
	"super_pressed",
	"dp_pressed",
	"sp214k_pressed",
	"sp623k_pressed",
	"dash_pressed",
	"backdash_pressed",
	"100p_pressed",
]


static func empty() -> InputFrame:
	return InputFrame.new()


static func from_dict(src: Dictionary) -> InputFrame:
	var frame := InputFrame.new()
	if src.is_empty():
		return frame
	frame.input_dir = int(src.get("input_dir", 0))
	frame.crouch_pressed = bool(src.get("crouch_pressed", false))
	frame.jump_pressed = bool(src.get("jump_pressed", false))
	frame.st_lp_pressed = bool(src.get("st_lp_pressed", false))
	frame.st_mp_pressed = bool(src.get("st_mp_pressed", false))
	frame.st_hp_pressed = bool(src.get("st_hp_pressed", false))
	frame.st_lk_pressed = bool(src.get("st_lk_pressed", false))
	frame.st_mk_pressed = bool(src.get("st_mk_pressed", false))
	frame.st_hk_pressed = bool(src.get("st_hk_pressed", false))
	frame.throw_pressed = bool(src.get("throw_pressed", false))
	frame.attack_type = str(src.get("attack_type", "none"))
	frame.character_id = str(src.get("character_id", "UNKNOWN"))
	frame.spm1_pressed = bool(src.get("spm1_pressed", false))
	frame.spm2_pressed = bool(src.get("spm2_pressed", false))
	frame.spm3_pressed = bool(src.get("spm3_pressed", false))
	frame.fireballL_pressed = bool(src.get("fireballL_pressed", false))
	frame.fireballM_pressed = bool(src.get("fireballM_pressed", false))
	frame.fireballH_pressed = bool(src.get("fireballH_pressed", false))
	frame.super_pressed = bool(src.get("super_pressed", false))
	frame.dp_pressed = bool(src.get("dp_pressed", false))
	frame.sp214k_pressed = bool(src.get("sp214k_pressed", false))
	frame.sp623k_pressed = bool(src.get("sp623k_pressed", false))
	frame.dash_pressed = bool(src.get("dash_pressed", false))
	frame.backdash_pressed = bool(src.get("backdash_pressed", false))
	frame.p100_pressed = bool(src.get("100p_pressed", false))
	for key in src.keys():
		var key_name := str(key)
		if key_name not in KNOWN_KEYS:
			frame.extras[key_name] = src[key]
	return frame


func to_dict() -> Dictionary:
	var out := {
		"input_dir": input_dir,
		"crouch_pressed": crouch_pressed,
		"jump_pressed": jump_pressed,
		"st_lp_pressed": st_lp_pressed,
		"st_mp_pressed": st_mp_pressed,
		"st_hp_pressed": st_hp_pressed,
		"st_lk_pressed": st_lk_pressed,
		"st_mk_pressed": st_mk_pressed,
		"st_hk_pressed": st_hk_pressed,
		"throw_pressed": throw_pressed,
		"attack_type": attack_type,
		"character_id": character_id,
		"spm1_pressed": spm1_pressed,
		"spm2_pressed": spm2_pressed,
		"spm3_pressed": spm3_pressed,
		"fireballL_pressed": fireballL_pressed,
		"fireballM_pressed": fireballM_pressed,
		"fireballH_pressed": fireballH_pressed,
		"super_pressed": super_pressed,
		"dp_pressed": dp_pressed,
		"sp214k_pressed": sp214k_pressed,
		"sp623k_pressed": sp623k_pressed,
		"dash_pressed": dash_pressed,
		"backdash_pressed": backdash_pressed,
		"100p_pressed": p100_pressed,
	}
	if not extras.is_empty():
		out.merge(extras, true)
	return out


func merge_dict(src: Dictionary) -> void:
	var merged := to_dict()
	merged.merge(src, true)
	var rebuilt := InputFrame.from_dict(merged)
	_copy_from(rebuilt)


func _copy_from(other: InputFrame) -> void:
	input_dir = other.input_dir
	crouch_pressed = other.crouch_pressed
	jump_pressed = other.jump_pressed
	st_lp_pressed = other.st_lp_pressed
	st_mp_pressed = other.st_mp_pressed
	st_hp_pressed = other.st_hp_pressed
	st_lk_pressed = other.st_lk_pressed
	st_mk_pressed = other.st_mk_pressed
	st_hk_pressed = other.st_hk_pressed
	throw_pressed = other.throw_pressed
	attack_type = other.attack_type
	character_id = other.character_id
	spm1_pressed = other.spm1_pressed
	spm2_pressed = other.spm2_pressed
	spm3_pressed = other.spm3_pressed
	fireballL_pressed = other.fireballL_pressed
	fireballM_pressed = other.fireballM_pressed
	fireballH_pressed = other.fireballH_pressed
	super_pressed = other.super_pressed
	dp_pressed = other.dp_pressed
	sp214k_pressed = other.sp214k_pressed
	sp623k_pressed = other.sp623k_pressed
	dash_pressed = other.dash_pressed
	backdash_pressed = other.backdash_pressed
	p100_pressed = other.p100_pressed
	extras = other.extras.duplicate(true)
