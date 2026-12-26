class_name TimeFrames extends RefCounted
## Pure time-domain conversions (Issue #94).
##
## Single definitions moved out of Movement (Node2D shell) so the pure
## core does not depend on the scene shell. Movement delegates here;
## semantics are unchanged (see Movement comments for the two
## seconds->frames families).

const LANDING_FORCED_LOCK_FRAMES: int = 5
const LANDING_INTERRUPT_FRAMES: int = 1

const ACTIONABLE_INPUT_KEYS: Array = [
	"crouch_pressed",
	"jump_pressed",
	"st_lp_pressed", "st_mp_pressed", "st_hp_pressed",
	"st_lk_pressed", "st_mk_pressed", "st_hk_pressed",
	"spm1_pressed", "spm2_pressed", "spm3_pressed",
	"fireballL_pressed", "fireballM_pressed", "fireballH_pressed",
	"dp_pressed", "super_pressed",
	"dash_pressed", "backdash_pressed",
	"throw_pressed", "100p_pressed",
	"sp214k_pressed", "sp623k_pressed",
]


static func has_actionable_input(input_data: Dictionary) -> bool:
	if int(input_data.get("input_dir", 0)) != 0:
		return true
	for key in ACTIONABLE_INPUT_KEYS:
		if bool(input_data.get(key, false)):
			return true
	return false


static func seconds_to_lock_frames(seconds: float) -> int:
	if seconds <= 0.0:
		return 0
	var fps: float = float(Engine.physics_ticks_per_second)
	return int(floor(seconds * fps)) + 1


static func seconds_to_frames_nearest(seconds: float) -> int:
	if seconds <= 0.0:
		return 0
	var fps: float = float(Engine.physics_ticks_per_second)
	return int(round(seconds * fps))


static func logic_frames_to_physics_frames(logic_frames: float) -> int:
	if logic_frames <= 0.0:
		return 0
	var ratio: float = float(Engine.physics_ticks_per_second) / float(60.0)
	return int(round(logic_frames * ratio))
