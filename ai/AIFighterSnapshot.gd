class_name AIFighterSnapshot extends RefCounted
## Pure fighter view for AI decisions.
##
## Capture fills this from the live fighter, CombatClock, and fighter HP.
## Decision code reads these fields and does not walk parent nodes,
## healthbars, scene groups, or AnimationPlayer clips.

var name: String = ""
var seat: String = "?"
var character_id: String = "UNKNOWN"
var global_position: Vector2 = Vector2.ZERO
var facing_direction: float = 1.0
var current_health: float = 0.0
var health_depleted: bool = false
var attack_type: String = "st_mp"
var attack_start_frame: int = 0
var blockstun_frames: int = 0
var hitstun_frames: int = 0
var clip: String = ""
var logic_frame: float = 0.0
var length_logic_frames: float = 0.0
var is_attacking: bool = false
var is_blocking: bool = false
var is_hit: bool = false
var is_knockfly: bool = false
var is_dashing: bool = false
var is_backdashing: bool = false
var is_air_attacking: bool = false
var is_spmove: bool = false
var has_move_set: bool = false
var on_floor: bool = true
var can_dash: bool = false
var can_start_ground_attack: bool = false
var can_jump: bool = false
var can_start_air_attack: bool = false
var arena_left: float = 0.0
var arena_right: float = 1600.0


func is_on_floor() -> bool:
	return on_floor


func is_health_depleted() -> bool:
	return health_depleted
