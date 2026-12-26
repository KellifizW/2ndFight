class_name RoundSim extends RefCounted
## Pure round, HP, and timer.
##
## HP math, KO checks, and the round countdown live here. The countdown
## stays in wall-clock seconds (99). This slice does not convert the
## timer to physics or logic frames. Healthbar and CountdownTimer are
## display shells that read these values.

const DEFAULT_MAX_HEALTH: float = 100.0
const DEFAULT_ROUND_SECONDS: int = 99

var max_health: float = DEFAULT_MAX_HEALTH
var remaining_seconds: int = DEFAULT_ROUND_SECONDS
var total_seconds: int = DEFAULT_ROUND_SECONDS
var timer_finished: bool = false


func reset(round_seconds: int = DEFAULT_ROUND_SECONDS, health_cap: float = DEFAULT_MAX_HEALTH) -> void:
	max_health = health_cap
	total_seconds = round_seconds
	remaining_seconds = round_seconds
	timer_finished = false


static func clamp_health(value: float, health_cap: float = DEFAULT_MAX_HEALTH) -> float:
	return clampf(value, 0.0, health_cap)


static func apply_damage(current: float, damage: float, health_cap: float = DEFAULT_MAX_HEALTH) -> float:
	return clamp_health(current - damage, health_cap)


static func is_defeated(hp: float) -> bool:
	return hp <= 0.0


## Advance the round clock by one wall-clock second.
## Matches the old CountdownTimer: count 99 down to 0, then one extra
## tick clamps at 0 and reports finished.
func tick_second() -> bool:
	if timer_finished:
		return false
	remaining_seconds -= 1
	if remaining_seconds < 0:
		remaining_seconds = 0
		timer_finished = true
		return true
	return false
